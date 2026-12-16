import AchievementCore
import AgentRuntime
import ContextRouting
import Foundation
import LibraryCore
import Observation
import ReaderAgent
import ReaderCore
import ReadingSessionCore
import ReflectionCore
import RetrievalCore

extension Notification.Name {
    /// Posted after a reflection, conversation message, or deletion changes the
    /// archive (not for background reloads).
    static let reflectionArchiveDidChange = Notification.Name("elsepage.reflectionArchiveDidChange")
}

/// Presentation state for the local Reflection archive, the structured Journal,
/// and explicit ReaderAgent replies. It does not know provider HTTP, credentials,
/// or retrieval details.
@MainActor @Observable
final class ThoughtsModel {
    private let archive: ReflectionArchiveService
    private let journalService: JournalEntryService
    private let readerAgent: ReaderAgent
    private let traceRepository: (any RoutingTraceRepository)?
    private let reflections: any ReflectionRepository
    private let makePolishService: (@MainActor () async -> TranscriptPolishService?)?
    let achievements: AchievementModel?
    /// FIX-01: counts user-initiated follow-ups in conversations opened from the
    /// archive against the reflection's reading session.
    let recordAgentDiscussion: AgentDiscussionRecorder?

    private(set) var entries: [ReflectionArchiveEntry] = []
    private(set) var journalEntries: [JournalEntry] = []
    private(set) var isLoading = false
    private(set) var replyingTo: ReflectionID?
    /// Latest stored trace per reflection, used for archive disclosure.
    private(set) var tracesByReflection: [ReflectionID: ContextPlanTrace] = [:]
    private var isBackfillingReplies = false
    private(set) var hasLoaded = false
    private var needsRefresh = true
    var errorMessage: String?

    init(
        books: any BookRepository,
        reflections: any ReflectionRepository,
        sessions: any ReadingSessionRepository,
        reading: any ReadingRepository,
        index: any BookIndexRepository,
        journal: any JournalRepository,
        readerAgent: ReaderAgent,
        makePolishService: (@MainActor () async -> TranscriptPolishService?)? = nil,
        traceRepository: (any RoutingTraceRepository)? = nil,
        achievements: AchievementModel? = nil,
        recordAgentDiscussion: AgentDiscussionRecorder? = nil
    ) {
        archive = ReflectionArchiveService(books: books, reflections: reflections)
        journalService = JournalEntryService(
            books: books, reflections: reflections,
            sessions: sessions, index: index, reading: reading, journal: journal
        )
        self.reflections = reflections
        self.readerAgent = readerAgent
        self.makePolishService = makePolishService
        self.traceRepository = traceRepository
        self.achievements = achievements
        self.recordAgentDiscussion = recordAgentDiscussion
    }

    /// Forces a full archive reload (pull-to-refresh, data wipe, or explicit
    /// invalidation). Only assigns changed snapshots so hidden/unchanged tabs
    /// don't trigger whole-list SwiftUI rebuilds.
    func reload() async {
        guard !isLoading else { return }
        let showsInitialLoading = !hasLoaded
        if showsInitialLoading { isLoading = true }
        let interval = Perf.shared.begin(.tabReloadThoughts)
        Perf.shared.event("thoughts.reload.begin")
        defer {
            if showsInitialLoading { isLoading = false }
            Perf.shared.end(interval)
            Perf.shared.event("thoughts.reload.end")
        }
        do {
            let freshEntries = try await archive.recentEntries()
            if entries != freshEntries {
                entries = freshEntries
            }
            if let traceRepository {
                var traces: [ReflectionID: ContextPlanTrace] = [:]
                for entry in freshEntries {
                    if let trace = try? await traceRepository.latestTrace(for: entry.reflection.id.description) {
                        traces[entry.reflection.id] = trace
                    }
                }
                if tracesByReflection != traces {
                    tracesByReflection = traces
                }
            }
            let freshJournal = try await journalService.recentEntries()
            if journalEntries != freshJournal {
                journalEntries = freshJournal
            }
            errorMessage = nil
            hasLoaded = true
            needsRefresh = false
            scheduleMissingReplyBackfill()
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func markNeedsRefresh() {
        needsRefresh = true
    }

    /// First appearance loads once; later tab switches reuse the cached archive
    /// unless a write notified `.reflectionArchiveDidChange`.
    func reloadIfNeeded() async {
        guard !hasLoaded || needsRefresh else {
            Perf.shared.event("thoughts.reload.skip")
            return
        }
        await reload()
    }

    private enum AutomaticReplyOutcome: Equatable {
        case completed
        case providerUnavailable
        case failed
    }

    private func scheduleMissingReplyBackfill() {
        guard !isBackfillingReplies else { return }
        let missing = entries.filter { entry in
            entry.derivedAgentResponse == nil || entry.summary == nil
        }
        guard !missing.isEmpty else { return }

        isBackfillingReplies = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isBackfillingReplies = false }

            for entry in missing {
                guard !Task.isCancelled else { return }
                let outcome = await self.ensureReplyAndSummary(for: entry.reflection)
                if outcome == .providerUnavailable { return }
            }
        }
    }

    private func ensureReplyAndSummary(for reflection: Reflection) async -> AutomaticReplyOutcome {
        guard replyingTo == nil else { return .failed }
        replyingTo = reflection.id
        defer { replyingTo = nil }

        var outcome: AutomaticReplyOutcome = .failed
        for await event in readerAgent.respond(to: reflection.id) {
            switch event {
            case .completed, .summaryGenerated:
                outcome = .completed
                await reload()
            case .failed(.providerNotConfigured):
                return .providerUnavailable
            case .failed:
                return .failed
            case .contextPrepared(let connection):
                if let connection, let achievements,
                   let connected = try? await reflections.reflection(id: connection.sourceReflectionID) {
                    await achievements.handle(.reflection(
                        reflection,
                        connectedSource: .init(reflection: connected, bookID: connected.bookID),
                        now: Date()
                    ))
                }
            case .started, .textDelta, .citationsValidated, .contextDisclosed, .cancelled:
                break
            }
        }
        return outcome
    }

    func makeConversation(for reflection: Reflection) -> ReflectionConversationModel {
        ReflectionConversationModel(
            reflection: reflection,
            repository: reflections,
            readerAgent: readerAgent,
            makePolishService: makePolishService,
            achievements: achievements,
            recordAgentDiscussion: recordAgentDiscussion
        )
    }

    /// JRNL-01/02: persists the user's edit of an Agent-drafted "What I think"
    /// bullet and refreshes the Journal. No-ops on unchanged or empty text.
    func applyThoughtEdit(_ thought: JournalThought, newText: String) async {
        let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != thought.thought else { return }
        do {
            try await journalService.applyUserEdit(thoughtID: thought.id, newText: trimmed)
            await reload()
        } catch {
            errorMessage = "修改没能保存到本机。"
        }
    }

    private static func message(for failure: ReaderAgentFailure) -> String {
        switch failure {
        case .missingReflection: "找不到这条阅读记录。"
        case .providerNotConfigured: "请先配置并测试 AI 服务。"
        case .emptyResponse: "AI 服务没有返回可显示的内容。"
        case .emptyUserMessage: "请先写下想继续说的内容。"
        case .persistence: "AI 回应无法保存到本机。"
        case .runtime(let failure):
            switch failure {
            case .authentication: "API 密钥无效或没有访问权限。"
            case .rateLimited: "AI 服务请求过于频繁，请稍后再试。"
            case .providerUnavailable: "AI 服务暂时不可用。"
            case .network: "网络连接失败。"
            case .malformedProviderResponse: "AI 服务返回了无法识别的响应。"
            case .budgetExceeded: "本次 AI 请求超出时间或调用预算。"
            case .unknown: "页外暂时无法完成回应。"
            }
        }
    }
}
