import AchievementCore
import AgentRuntime
import AppInfrastructure
import ContextEngineering
import Foundation
import ModelProviders
import Observation
import Persistence
import ReaderAgent
import ReadingSessionCore
import ReflectionCore
import RetrievalCore

@MainActor @Observable
final class AppModel {
    private(set) var library: LibraryModel?
    private(set) var thoughts: ThoughtsModel?
    private(set) var myMind: MyMindModel?
    private(set) var settings: SettingsRootModel?
    private(set) var achievements: AchievementModel?
    private(set) var startupError: String?
    /// A file URL received via "用 ReadLoop 打开" (Files / Share Sheet / AirDrop)
    /// while the library wasn't ready yet (e.g. during cold launch). Buffered until
    /// `start()` has finished wiring the object graph, then imported once.
    private var pendingImportURL: URL?
    /// Set when an external document import lands, so AppShell can surface the
    /// result by switching to 书架.
    var openLibraryAfterExternalImport = false
    /// Non-nil while the first-launch onboarding (PRD §11) is presented over
    /// the tab shell. AppShell shows it as a full-screen cover and calls
    /// `completeOnboarding()` when the flow finishes; settable because the
    /// cover's item binding lives there.
    var onboarding: OnboardingModel?
    /// Onboarding completion flag ("onboarding.hasCompleted"). It lives in the
    /// standard UserDefaults domain, which 「清除所有本地数据」(Phase 1) removes
    /// without preservation — that dependency is what re-triggers the flow
    /// after a wipe (ONB-03), so there is no extra reset wiring anywhere.
    private let onboardingCompletionStore = OnboardingCompletionStore()

    func start() async {
        #if DEBUG
        // Phase-0: enable in-process interaction-performance sampling (Perf.swift).
        Perf.shared.enable()
        DebugLoop.shared.start()
        #endif
        guard library == nil, startupError == nil else { return }
        // Warm the baked paper tile once during launch so the first switch to a
        // paper tab never pays for the grain render on the main thread.
        _ = StudyPaperGrain.tile
        do {
            let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let databaseDirectory = support.appendingPathComponent("Database", isDirectory: true)
            try FileManager.default.createDirectory(at: databaseDirectory, withIntermediateDirectories: true)
            // GRDB's migrator is synchronous. Keep the v1–v26 cold-start
            // migration off the main actor, then resume object-graph assembly
            // here so startupError and all observable models retain their
            // existing lifecycle and error semantics.
            let database = try await AppDatabase.openOffMain(
                path: databaseDirectory.appendingPathComponent("readloop.sqlite").path
            )
            let books = GRDBBookRepository(database: database)
            let reading = GRDBReadingRepository(database: database)
            let sessions = GRDBReadingSessionRepository(database: database)
            let reflections = GRDBReflectionRepository(database: database)
            let audioStore = AudioFileStore.live()
            let referencedAudioFiles = Set(try await reflections.allAudioFileNames())
            _ = try audioStore.recover(referencedFileNames: referencedAudioFiles)
            let journal = GRDBJournalRepository(database: database)
            let brain = GRDBBrainRepository(database: database)
            let brainStore = GRDBBrainEmbeddingStore(database: database)
            let bookIndex = GRDBBookIndexRepository(database: database)
            let providerConfigurations = GRDBProviderConfigurationRepository(database: database)
            let secrets = KeychainSecretStore()
            let routingTraces = GRDBRoutingTraceRepository(database: database)
            // UI tests swap the provider for a deterministic one; every other
            // build resolves the real configuration and Keychain credential.
            let modelClientFactory: any ModelClientFactory = {
                #if DEBUG
                if let fake = FakeModelProvider.fromLaunchArguments() { return fake }
                #endif
                return ConfiguredModelClientFactory(
                    configurations: providerConfigurations,
                    secrets: secrets
                )
            }()
            // Resolves the configured embedding provider (separate model, enabled
            // in Settings) at run time. Returns nil when disabled, so semantic
            // retrieval degrades to lexical without rebuilding the object graph.
            let makeEmbeddingProvider: @Sendable () async -> (any EmbeddingProvider)? = { [providerConfigurations, secrets] in
                guard let configuration = try? await providerConfigurations.currentConfiguration(),
                      let model = configuration.embeddingModelID, !model.isEmpty,
                      let key = try? await secrets.secret(for: configuration.effectiveEmbeddingSecretReference), !key.isEmpty else { return nil }
                return try? OpenAICompatibleEmbeddingProvider(configuration: configuration, apiKey: key)
            }
            // Optional cross-encoder rerank gate (RAG precision). Resolved at
            // query time so Settings enable/disable takes effect immediately.
            let makeReranker: @Sendable () async -> (any Reranker)? = { [providerConfigurations, secrets] in
                guard let configuration = try? await providerConfigurations.currentConfiguration(),
                      let model = configuration.rerankerModelID, !model.isEmpty,
                      let key = try? await secrets.secret(for: configuration.effectiveRerankerSecretReference), !key.isEmpty else { return nil }
                return try? SiliconFlowReranker(configuration: configuration, apiKey: key)
            }
            // 大脑维护路径(v1.1 Phase 17):检索 + 投影共用同一个 BrainRetriever;
            // 投影观测(v25)可选,接线以便在 Settings 诊断观测投影行为。
            let brainRetriever = BrainRetriever(items: brain, store: brainStore, embeddingProvider: makeEmbeddingProvider)
            let brainProjection = BrainProjectionService(
                items: brain,
                retriever: brainRetriever,
                traceRepository: GRDBBrainProjectionTraceRepository(database: database)
            )
            let readerContextBuilder = ReaderAgentContextBuilder(
                retriever: LocalBookRetriever(repository: bookIndex, embeddingProvider: makeEmbeddingProvider, reranker: makeReranker),
                repository: bookIndex
            )
            let readerAgent = ReaderAgent(
                reflections: reflections,
                models: modelClientFactory,
                contextBuilder: readerContextBuilder,
                sessionContextBuilder: SessionContextBuilder(
                    sessions: sessions,
                    reading: reading,
                    reflections: reflections
                ),
                brainRetriever: brainRetriever,
                projection: brainProjection,
                traceRepository: routingTraces,
                // Reflection semantic recall lane (Phase 5): query-time embed behind
                // a process-local cache; nil provider degrades to lexical. Memory
                // recall rides the brain lane, not a separate semantic lane.
                semanticRanking: QueryTimeSemanticRanking(embeddingFactory: makeEmbeddingProvider),
                summaryService: ReflectionSummaryService(clientFactory: modelClientFactory)
            )
            let readerHelpService = ReaderHelpService(
                models: modelClientFactory,
                contextBuilder: readerContextBuilder
            )
            let textAnnotations = GRDBTextAnnotationRepository(database: database)
            // Standalone voice-polish chain sharing the same BYOK provider (independent of ReaderAgent).
            // Re-checked every time a reflection sheet opens, so the polish button appears as soon
            // as a provider is configured even if the key is added after launch.
            let makePolishService: @MainActor () async -> TranscriptPolishService? = { [providerConfigurations, modelClientFactory] in
                guard (try? await providerConfigurations.currentConfiguration()) != nil else { return nil }
                return TranscriptPolishService(clientFactory: modelClientFactory)
            }
            let files = try BookFileStore(directory: support.appendingPathComponent("Books", isDirectory: true))
            let readium = ReadiumServices()
            let indexCoordinator = BookIndexCoordinator(
                repository: bookIndex,
                readium: readium,
                files: files,
                embeddings: makeEmbeddingProvider
            )
            let ragManagement = RAGManagementModel(
                service: BookIndexStatusService(
                    books: books,
                    repository: bookIndex,
                    currentEmbeddingModel: { await makeEmbeddingProvider()?.modelIdentifier }
                ),
                coordinator: indexCoordinator
            )
            library = LibraryModel(
                books: books,
                reading: reading,
                sessions: sessions,
                reflections: reflections,
                readerAgent: readerAgent,
                readerHelpService: readerHelpService,
                textAnnotations: textAnnotations,
                makePolishService: makePolishService,
                files: files,
                metadataReader: ReadiumMetadataReader(readium: readium),
                readium: readium,
                indexCoordinator: indexCoordinator,
                bookIndex: bookIndex,
                audioStore: audioStore
            )
            let chatSettings = ProviderSettingsModel(configurations: providerConfigurations, secrets: secrets)
            let ragSettings = RAGSettingsModel(chat: chatSettings, books: books, indexCoordinator: indexCoordinator)
            let diagnosticsSettings = DiagnosticsModel(traceRepository: routingTraces)
            let dataSettings = DataSettingsModel(
                books: books,
                reflections: reflections,
                brain: brain,
                files: files,
                audioStore: audioStore,
                exporter: PersonalDataExporter(
                    books: books,
                    reading: reading,
                    sessions: sessions,
                    reflections: reflections,
                    journal: journal,
                    brain: brain,
                    audioData: { fileName in
                        guard let url = try? audioStore.url(for: fileName) else { return nil }
                        return try? Data(contentsOf: url)
                    }
                ),
                indexCoordinator: indexCoordinator,
                wipeService: LocalDataWipeService(database: database, secrets: secrets),
                onDataDeleted: { [weak self] in
                    await self?.library?.reload()
                    await self?.thoughts?.reload()
                },
                onMemoriesCleared: { [weak self] in
                    await self?.myMind?.reload()
                },
                onAllDataWiped: { [weak self] in
                    await self?.rebuildAfterWipe()
                }
            )
            settings = SettingsRootModel(
                chat: chatSettings,
                rag: ragSettings,
                diagnostics: diagnosticsSettings,
                data: dataSettings,
                ragManagement: ragManagement
            )
            let achievements = AchievementModel(
                service: AchievementService(
                    repository: GRDBAchievementRepository(database: database),
                    reflections: reflections
                )
            )
            thoughts = ThoughtsModel(
                books: books,
                reflections: reflections,
                sessions: sessions,
                reading: reading,
                index: bookIndex,
                journal: journal,
                readerAgent: readerAgent,
                makePolishService: makePolishService,
                traceRepository: routingTraces,
                achievements: achievements,
                recordAgentDiscussion: { [library] sessionID in
                    _ = try? await library?.sessionService.recordAgentDiscussion(id: sessionID)
                }
            )
            myMind = MyMindModel(
                brain: brain,
                reflections: reflections,
                books: books,
                sessions: sessions,
                achievements: achievements,
                readerAgent: readerAgent
            )
            self.achievements = achievements
            await settings?.loadAll()
            await library?.reload()
            await library?.resumeBookIndexing()
            await achievements.reload()
            // Warm the other two tab caches in the background so the first tap
            // on 想法 / 我的 is instant too. Queries run off the main actor.
            Task { await self.thoughts?.reloadIfNeeded() }
            Task { await self.myMind?.reloadIfNeeded() }
            await importPendingIfReady()
            #if DEBUG
            // UI-test/QA fixture: `-seed-library` fills an empty shelf with the
            // bundled sample EPUBs so drag-swap can be exercised.
            if ProcessInfo.processInfo.arguments.contains("-seed-library") {
                await library?.importDebugBooksIfNeeded()
            }
            #endif
            presentOnboardingIfFirstLaunch()
        } catch {
            startupError = error.localizedDescription
        }
    }

    /// Retry a failed cold start without relaunching. `start()` guards on
    /// `startupError`, so clear it first. If the graph made it far enough to
    /// have a library, retry the loads that could have failed instead of
    /// rebuilding the whole graph (which would leak the existing one).
    func retryStartup() async {
        startupError = nil
        if library == nil {
            await start()
        } else {
            await library?.reload()
            await settings?.loadAll()
            await achievements?.reload()
        }
    }

    /// Entry point for documents delivered by the system ("用 ReadLoop 打开").
    /// Safe to call before or after startup; the URL is drained once the library exists.
    func handleIncoming(_ url: URL) async {
        pendingImportURL = url
        await importPendingIfReady()
    }

    /// Full reset after 清除所有本地数据: drops the whole object graph (models hold
    /// caches — books, memories, provider state, reader sessions) and rebuilds
    /// it from the wiped stores, so the app lands on the Today empty state in
    /// the same session without a relaunch.
    func rebuildAfterWipe() async {
        library = nil
        thoughts = nil
        myMind = nil
        settings = nil
        achievements = nil
        startupError = nil
        await start()
    }

    private func importPendingIfReady() async {
        guard let url = pendingImportURL, let library else { return }
        pendingImportURL = nil
        await library.importBook(url)
        openLibraryAfterExternalImport = true
    }

    /// Decides whether the first-launch flow should be presented. Runs at the
    /// end of every `start()` (fresh launch and post-wipe rebuild alike).
    /// Existing content — books already imported or a configured provider —
    /// marks an upgrading user: the flow completes silently instead of
    /// interrupting them (PRD §11 不打断已导入用户).
    private func presentOnboardingIfFirstLaunch() {
        guard onboarding == nil else { return }
        switch OnboardingLaunchResolver.decide(
            hasCompletedBefore: onboardingCompletionStore.hasCompletedBefore,
            hasBooksInLibrary: !(library?.books.isEmpty ?? true),
            hasProviderConfiguration: settings?.chat.isConfigured ?? false
        ) {
        case .notNeeded:
            break
        case .completeSilently:
            onboardingCompletionStore.setCompleted()
        case .showFlow:
            guard let library, let settings else { return }
            onboarding = OnboardingModel(library: library, provider: settings.chat)
        }
    }

    /// Finishes the onboarding flow: persists the completion flag (absent again
    /// after 清除所有本地数据, which is what re-triggers the flow) and removes
    /// the cover.
    func completeOnboarding() {
        onboardingCompletionStore.setCompleted()
        onboarding = nil
    }
}
