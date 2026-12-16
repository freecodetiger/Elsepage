import AchievementCore
import AppInfrastructure
import BrainCore
import ContextEngineering
import LibraryCore
import ReaderAgent
import ReaderCore
import ReflectionCore
import SwiftUI
import UIKit

/// 「我的大脑」(docs/brain.md §14): Thoughts / Questions / Memories 三分区。
/// Thoughts and Questions live in the Brain store and are editable (never
/// manually created — they form through reading, phase 17); Memories keep the
/// full verification & audit action set. Sections stay calm until content forms.
struct MyMindView: View {
    @Bindable var model: MyMindModel
    @Bindable var settings: SettingsRootModel
    @Bindable var achievements: AchievementModel
    let bookCover: (Book) -> UIImage?
    let loadBookCover: (Book) async -> Void
    let openSource: (Book, BookLocator) -> Void

    @State private var expandedMemoryID: BrainItemID?
    @State private var editingMemory: BrainMemory?
    @State private var forgettingMemory: BrainMemory?
    @State private var editText = ""
    @State private var showsSettings = false
    @State private var showsAchievements = false
    @State private var showsSearch = false
    @State private var searchText = ""
    @State private var showsRetiredMemories = false
    @State private var evidenceByMemory: [BrainItemID: MemoryEvidence] = [:]
    @State private var selectedThought: Thought?
    @State private var selectedQuestion: Question?
    @State private var questionBookTitles: [BrainItemID: String] = [:]
    @State private var loadedQuestionBooks: Set<BrainItemID> = []
    @State private var discussingItem: BrainItem?
    @State private var editingThought: Thought?
    @State private var editingQuestion: Question?
    @State private var selectedFacet: MindFacet = {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "-debug-mind-facet"), args.indices.contains(index + 1) {
            switch args[index + 1] {
            case "questions": return .questions
            case "memories": return .memories
            default: break
            }
        }
        #endif
        return .thoughts
    }()
    @Namespace private var facetNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isEmpty: Bool {
        model.memories.isEmpty && !model.hasBrainItems
    }

    private var normalizedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredThoughts: [Thought] {
        guard !normalizedQuery.isEmpty else { return model.thoughts }
        return model.thoughts.filter {
            $0.title.localizedCaseInsensitiveContains(normalizedQuery)
                || $0.statement.localizedCaseInsensitiveContains(normalizedQuery)
        }
    }

    private var filteredQuestions: [Question] {
        guard !normalizedQuery.isEmpty else { return model.questions }
        return model.questions.filter {
            $0.question.localizedCaseInsensitiveContains(normalizedQuery)
        }
    }

    private var filteredActiveMemories: [BrainMemory] {
        guard !normalizedQuery.isEmpty else { return model.activeMemories }
        return model.activeMemories.filter {
            $0.content.localizedCaseInsensitiveContains(normalizedQuery)
        }
    }

    private var filteredRetiredMemories: [BrainMemory] {
        guard !normalizedQuery.isEmpty else { return model.retiredMemories }
        return model.retiredMemories.filter {
            $0.content.localizedCaseInsensitiveContains(normalizedQuery)
        }
    }

    private var totalActiveCount: Int {
        filteredThoughts.count + filteredQuestions.count + filteredActiveMemories.count
    }

    init(
        model: MyMindModel,
        settings: SettingsRootModel,
        achievements: AchievementModel,
        bookCover: @escaping (Book) -> UIImage? = { _ in nil },
        loadBookCover: @escaping (Book) async -> Void = { _ in },
        openSource: @escaping (Book, BookLocator) -> Void
    ) {
        self.model = model
        self.settings = settings
        self.achievements = achievements
        self.bookCover = bookCover
        self.loadBookCover = loadBookCover
        self.openSource = openSource
    }

    var body: some View {
        NavigationStack {
            ZStack {
                stateView
            }
            .studyPaperCanvas()
            .overlay(alignment: .top) {
                floatingControls
            }
            .toolbar(.hidden, for: .navigationBar)
            // 看法沉淀 (PRD §10.3): the first memories forming (and the empty state
            // handing over to them) land as a quiet cross-fade.
            .animation(ElsepageMotion.moment(reduceMotion), value: model.memories.isEmpty)
            .navigationDestination(isPresented: $showsAchievements) { achievementsDestination }
            .task { await model.reloadIfNeeded() }
            .onAppear { Perf.shared.event("tab.appear mymind") }
            .onDisappear { Perf.shared.event("tab.disappear mymind") }
        }
        .sheet(isPresented: $showsSettings) {
            SettingsView(model: settings)
        }
        .achievementToast(achievements)
        .alert("暂时无法完成操作", isPresented: errorBinding) {
            Button("好") {}
        } message: {
            Text(model.errorMessage ?? "")
        }
        .alert("修改这条记忆", isPresented: editingBinding) {
            TextField("新的说法", text: $editText)
            Button("取消", role: .cancel) {}
            Button("保存") { commitMemoryEdit() }
        }
        .sheet(isPresented: editingThoughtBinding) { thoughtEditor }
        .sheet(isPresented: editingQuestionBinding) { questionEditor }
        .sheet(isPresented: discussingBinding) {
            if let item = discussingItem {
                BrainDiscussionSheet(item: item) { text in
                    try await model.continueThinking(item: item, text: text)
                }
            }
        }
        .confirmationDialog("忘记这条记忆？", isPresented: forgettingBinding, titleVisibility: .visible) {
            Button("忘记", role: .destructive) {
                guard let memory = forgettingMemory else { return }
                forgettingMemory = nil
                Task { await model.delete(memory) }
            }
            Button("取消", role: .cancel) { forgettingMemory = nil }
        } message: {
            Text("这条记忆会被永久删除，无法撤销。")
        }
    }

    // MARK: - Floating Liquid Glass controls

    private var floatingControls: some View {
        HStack(spacing: ElsepageSpacing.sm) {
            if showsSearch {
                ElsepageSearchField(
                    text: $searchText,
                    prompt: "搜索看法、问题或记忆",
                    autoFocus: true,
                    showsBackground: false
                )
                .elsepageFloatingGlass(Capsule())

                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        showsSearch = false
                        searchText = ""
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(ElsepageColor.accent)
                        .frame(width: ElsepageSpacing.touchTarget, height: ElsepageSpacing.touchTarget)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .elsepageFloatingGlass(Circle())
                .accessibilityLabel("结束搜索")
            } else {
                ElsepageFloatingGlassButton(systemName: "magnifyingglass", accessibilityLabel: "搜索") {
                    withAnimation(.snappy(duration: 0.2)) { showsSearch = true }
                }
                Spacer(minLength: 0)
                ElsepageFloatingGlassButton(systemName: "rosette", accessibilityLabel: "成就") {
                    showsAchievements = true
                }
                .overlay(alignment: .topTrailing) {
                    if !achievements.unlocked.isEmpty {
                        Circle()
                            .fill(ElsepageColor.accent)
                            .frame(width: 6, height: 6)
                            .offset(x: -9, y: 9)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                ElsepageFloatingGlassButton(systemName: "gearshape", accessibilityLabel: "设置") {
                    showsSettings = true
                }
            }
        }
        .padding(.horizontal, ElsepageSpacing.page)
        .padding(.top, 6)
    }

    /// The body expression is deliberately split into small sub-expressions —
    /// the single-expression form outgrew the type-checker budget.
    private var stateView: some View {
        Group {
            if model.isLoading && isEmpty {
                ProgressView("正在整理对你的理解…")
                    .tint(ElsepageColor.accent)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                content
                    .transition(.moment(reduceMotion))
            }
        }
    }

    private var thoughtEditor: some View {
        Group {
            if let thought = editingThought {
                BrainItemEditorSheet(
                    title: "修改这个看法",
                    textTitle: "看法",
                    initialText: thought.statement,
                    secondaryTitle: "标题",
                    initialSecondaryText: thought.title,
                    stages: ThoughtStage.allCases,
                    selectedStage: thought.stage,
                    stageLabel: { brainStageLabel($0) },
                    onSave: { title, statement, stage in
                        guard let title else { return }
                        Task { await model.editThought(thought, title: title, statement: statement, stage: stage) }
                    }
                )
            }
        }
    }

    private var questionEditor: some View {
        Group {
            if let question = editingQuestion {
                BrainItemEditorSheet(
                    title: "修改这个问题",
                    textTitle: "问题",
                    initialText: question.question,
                    secondaryTitle: nil,
                    initialSecondaryText: nil,
                    stages: QuestionState.allCases,
                    selectedStage: question.state,
                    stageLabel: { brainStateLabel($0) },
                    onSave: { _, text, state in
                        Task { await model.editQuestion(question, text: text, state: state) }
                    }
                )
            }
        }
    }

    private func commitMemoryEdit() {
        let claim = editText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let memory = editingMemory, !claim.isEmpty else { return }
        Task { await model.edit(memory, newClaim: claim) }
    }

    // MARK: - Editorial Masthead & Facets

    private var content: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                masthead
                    .padding(.bottom, 10)
                facetStrip
                    .padding(.bottom, 20)
                facetContent
            }
            .padding(.horizontal, ElsepageSpacing.page)
            .padding(.top, 66)
            .padding(.bottom, 32)
        }
        .navigationDestination(item: $selectedThought) { brainThoughtDestination($0) }
        .navigationDestination(item: $selectedQuestion) { brainQuestionDestination($0) }
        // Memory 更新 (PRD §10.3): confirmations/edits settle without a jump cut.
        .animation(ElsepageMotion.moment(reduceMotion), value: model.memories.map(\.id))
        .refreshable { await model.reload() }
    }

    private var masthead: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("我的")
                    .font(ElsepageFont.studyPageTitle)
                    .tracking(0.8)
                    .lineSpacing(4)
                    .foregroundStyle(ElsepageColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if totalActiveCount > 0 {
                    Text("\(totalActiveCount) 条")
                        .font(ElsepageFont.studyMeta)
                        .tracking(0.2)
                        .foregroundStyle(ElsepageColor.textTertiary)
                        .accessibilityLabel("共 \(totalActiveCount) 条沉淀")
                }
            }
        }
    }

    /// Swiss hairline facet switcher replacing the system segmented box.
    private var facetStrip: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                facetTab(.thoughts, title: "看法", count: filteredThoughts.count)
                facetTab(.questions, title: "问题", count: filteredQuestions.count)
                facetTab(.memories, title: "记忆", count: filteredActiveMemories.count)
            }
            Rectangle()
                .fill(ElsepageColor.border)
                .frame(height: ElsepageBorder.hairline)
        }
    }

    private func facetTab(_ facet: MindFacet, title: String, count: Int) -> some View {
        let isSelected = selectedFacet == facet
        return Button {
            if reduceMotion {
                selectedFacet = facet
            } else {
                withAnimation(.snappy(duration: 0.24)) {
                    selectedFacet = facet
                }
            }
        } label: {
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(title)
                        .font(isSelected ? ElsepageFont.studyControl : Font.system(.subheadline, weight: .regular))
                        .foregroundStyle(isSelected ? ElsepageColor.textPrimary : ElsepageColor.textSecondary)
                    if count > 0 {
                        Text("· \(count)")
                            .font(ElsepageFont.studyMeta)
                            .foregroundStyle(isSelected ? ElsepageColor.accent : ElsepageColor.textTertiary)
                    }
                }
                .frame(minHeight: ElsepageSpacing.touchTarget - 2)
                .padding(.horizontal, 2)

                ZStack {
                    Color.clear.frame(height: 1.5)
                    if isSelected {
                        Capsule()
                            .fill(ElsepageColor.accent)
                            .frame(height: 1.5)
                            .matchedGeometryEffect(id: "mindFacetBar", in: facetNamespace)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) \(count) 条")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var facetContent: some View {
        switch selectedFacet {
        case .thoughts:
            thoughtsFacet
        case .questions:
            questionsFacet
        case .memories:
            memoriesFacet
        }
    }

    // MARK: - Facet 1: Thoughts (Evolving Views)

    @ViewBuilder private var thoughtsFacet: some View {
        if model.thoughts.isEmpty {
            facetEmptyState(
                title: "看法会在反复阅读中慢慢长出来。",
                hint: "每次读后反思，页外会帮你把散落的灵感收拢成章。"
            )
        } else if filteredThoughts.isEmpty {
            searchEmptyState
        } else {
            VStack(spacing: 0) {
                ForEach(filteredThoughts, id: \.id) { thought in
                    MindThoughtCard(thought: thought) {
                        Haptics.cardExpanded()
                        selectedThought = thought
                    }
                }
            }
        }
    }

    // MARK: - Facet 2: Questions (Open Inquiries)

    @ViewBuilder private var questionsFacet: some View {
        if model.questions.isEmpty {
            facetEmptyState(
                title: "此刻还没有悬而未决的问题。",
                hint: "那些一时没有答案的追问，会安静留在这里等你重逢。"
            )
        } else if filteredQuestions.isEmpty {
            searchEmptyState
        } else {
            VStack(spacing: 0) {
                ForEach(filteredQuestions, id: \.id) { question in
                    MindQuestionCard(question: question, bookTitle: questionBookTitles[question.id]) {
                        Haptics.cardExpanded()
                        selectedQuestion = question
                    }
                    .task(id: question.id) {
                        await loadQuestionBookTitle(for: question)
                    }
                }
            }
        }
    }

    // MARK: - Facet 3: Memories (Long-Term Confirmed Profile)

    @ViewBuilder private var memoriesFacet: some View {
        if model.activeMemories.isEmpty && model.retiredMemories.isEmpty {
            facetEmptyState(
                title: "书房还没有记下关于你的偏好与脉络。",
                hint: "随着对话累积，长期记忆会自动沉淀，并随时由你修订。"
            )
        } else if filteredActiveMemories.isEmpty && filteredRetiredMemories.isEmpty {
            searchEmptyState
        } else {
            VStack(alignment: .leading, spacing: 20) {
                if !filteredActiveMemories.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(filteredActiveMemories, id: \.id) { memory in
                            row(for: memory)
                        }
                    }
                }

                if !filteredRetiredMemories.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Button {
                            withAnimation(ElsepageMotion.interactive(reduceMotion: reduceMotion)) {
                                showsRetiredMemories.toggle()
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Text("已归档记忆")
                                    .font(.footnote.weight(.medium))
                                    .foregroundStyle(ElsepageColor.textSecondary)
                                Text(String(format: "%02d", filteredRetiredMemories.count))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(ElsepageColor.textTertiary)
                                Spacer(minLength: 8)
                                Image(systemName: showsRetiredMemories ? "chevron.up" : "chevron.down")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(ElsepageColor.textTertiary)
                            }
                            .frame(minHeight: ElsepageSpacing.touchTarget)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("已归档记忆 \(filteredRetiredMemories.count) 条")

                        if showsRetiredMemories {
                            VStack(spacing: 0) {
                                ForEach(filteredRetiredMemories, id: \.id) { memory in
                                    row(for: memory)
                                }
                            }
                        }
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    private var searchEmptyState: some View {
        VStack(spacing: 10) {
            Text("书房里暂未翻到与「\(normalizedQuery)」相关的痕迹。")
                .font(ElsepageFont.studyEmptyWhisper)
                .tracking(0.5)
                .lineSpacing(8)
                .foregroundStyle(ElsepageColor.textPrimary)
                .multilineTextAlignment(.center)
            Text("换一个词，或回书架慢慢翻找。")
                .font(.footnote)
                .foregroundStyle(ElsepageColor.textTertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 88)
        .padding(.horizontal, 24)
    }

    private func facetEmptyState(title: String, hint: String) -> some View {
        VStack(spacing: 10) {
            Text(title)
                .font(ElsepageFont.studyEmptyWhisper)
                .tracking(0.5)
                .lineSpacing(8)
                .foregroundStyle(ElsepageColor.textPrimary)
                .multilineTextAlignment(.center)
            Text(hint)
                .font(.footnote)
                .foregroundStyle(ElsepageColor.textTertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 88)
        .padding(.horizontal, 24)
    }

    // MARK: - Achievements Gallery

    private var achievementsDestination: some View {
        let unlockedDates = Dictionary(
            achievements.unlocked.map { ($0.id, $0.unlockedAt) },
            uniquingKeysWith: { first, _ in first }
        )
        let columns = [
            GridItem(.flexible(), spacing: 14),
            GridItem(.flexible(), spacing: 14)
        ]

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("藏书票")
                        .font(ElsepageFont.studySectionTitle)
                        .tracking(0.4)
                        .lineSpacing(5)
                        .foregroundStyle(ElsepageColor.textPrimary)
                    Text("EX LIBRIS · 已收藏 \(unlockedDates.count) / \(Achievement.all.count) 枚")
                        .font(ElsepageFont.studyMeta)
                        .tracking(0.6)
                        .foregroundStyle(ElsepageColor.textTertiary)
                }
                .padding(.horizontal, ElsepageSpacing.page)

                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(Array(Achievement.all.enumerated()), id: \.element.id) { index, definition in
                        ExLibrisPlate(
                            definition: definition,
                            unlockedAt: unlockedDates[definition.id],
                            accent: index.isMultiple(of: 2) ? ElsepageColor.facetThought : ElsepageColor.facetMemory
                        )
                    }
                }
                .padding(.horizontal, ElsepageSpacing.page)
            }
            .padding(.top, 8)
            .padding(.bottom, 32)
        }
        .studyPaperCanvas()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }

    // MARK: - Detail Destinations

    private func brainThoughtDestination(_ thought: Thought) -> some View {
        BrainThoughtDetailView(
            thought: thought,
            bookCover: bookCover,
            loadBookCover: loadBookCover,
            evidenceLoader: { await model.brainEvidence(for: .thought(thought)) },
            revisionsLoader: { await model.brainRevisions(for: .thought(thought)) },
            contextLoader: { evidence in
                await model.brainEvidenceContext(for: evidence).map {
                    MemoryEvidence(reflectionText: $0.reflectionText, book: $0.book, locator: $0.locator)
                }
            },
            openSource: openSource,
            canContinueThinking: model.canContinueThinking,
            onContinueThinking: { discussingItem = .thought(thought) },
            onArchiveAsMemory: {
                Task { await model.archiveAsMemory(thought) }
            },
            onEdit: { editingThought = thought },
            onDelete: {
                Task {
                    await model.deleteThought(thought)
                    selectedThought = nil
                }
            }
        )
        .toolbar(.visible, for: .navigationBar)
    }

    private func brainQuestionDestination(_ question: Question) -> some View {
        // 可被关联的非 archived 想法(§18 addresses);空则详情页不显示该动作。
        let answerCandidates = model.thoughts.filter { $0.stage != .archived }
        return BrainQuestionDetailView(
            question: question,
            bookCover: bookCover,
            loadBookCover: loadBookCover,
            evidenceLoader: { await model.brainEvidence(for: .question(question)) },
            contextLoader: { evidence in
                await model.brainEvidenceContext(for: evidence).map {
                    MemoryEvidence(reflectionText: $0.reflectionText, book: $0.book, locator: $0.locator)
                }
            },
            openSource: openSource,
            canContinueThinking: model.canContinueThinking,
            onContinueThinking: { discussingItem = .question(question) },
            answerCandidates: answerCandidates,
            onResolve: { thoughtID in
                Task { await model.resolveQuestion(question, answeredBy: thoughtID) }
            },
            onEdit: { editingQuestion = question },
            onDelete: {
                Task {
                    await model.deleteQuestion(question)
                    selectedQuestion = nil
                }
            }
        )
        .toolbar(.visible, for: .navigationBar)
    }

    private func loadQuestionBookTitle(for question: Question) async {
        guard !loadedQuestionBooks.contains(question.id) else { return }
        loadedQuestionBooks.insert(question.id)
        let evidence = await model.brainEvidence(for: .question(question))
        for row in evidence {
            if case .reflection = row.source,
               let context = await model.brainEvidenceContext(for: row),
               let book = context.book {
                questionBookTitles[question.id] = book.title
                return
            }
        }
    }

    private func row(for memory: BrainMemory) -> some View {
        MemoryRow(
            memory: memory,
            isExpanded: expandedMemoryID == memory.id,
            evidence: evidenceByMemory[memory.id],
            bookCover: bookCover,
            loadBookCover: loadBookCover,
            onToggleEvidence: { toggleEvidence(memory) },
            onAccurate: { Task { await model.confirm(memory) } },
            onInaccurate: { Task { await model.markInaccurate(memory) } },
            onEdit: { startEdit(memory) },
            onDelete: { forgettingMemory = memory },
            openSource: openSource
        )
    }

    private func startEdit(_ memory: BrainMemory) {
        editingMemory = memory
        editText = memory.content
    }

    private func toggleEvidence(_ memory: BrainMemory) {
        if expandedMemoryID == memory.id {
            withAnimation(.snappy(duration: 0.24)) { expandedMemoryID = nil }
        } else {
            withAnimation(.snappy(duration: 0.24)) { expandedMemoryID = memory.id }
            Haptics.cardExpanded()
            if evidenceByMemory[memory.id] == nil {
                Task { await loadEvidence(for: memory) }
            }
        }
    }

    private func loadEvidence(for memory: BrainMemory) async {
        if let context = await model.memoryEvidenceContext(for: memory) {
            evidenceByMemory[memory.id] = MemoryEvidence(
                reflectionText: context.reflectionText,
                book: context.book,
                locator: context.locator
            )
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
    }

    private var editingBinding: Binding<Bool> {
        Binding(get: { editingMemory != nil }, set: { if !$0 { editingMemory = nil } })
    }

    private var forgettingBinding: Binding<Bool> {
        Binding(get: { forgettingMemory != nil }, set: { if !$0 { forgettingMemory = nil } })
    }

    private var editingThoughtBinding: Binding<Bool> {
        Binding(get: { editingThought != nil }, set: { if !$0 { editingThought = nil } })
    }

    private var editingQuestionBinding: Binding<Bool> {
        Binding(get: { editingQuestion != nil }, set: { if !$0 { editingQuestion = nil } })
    }

    private var discussingBinding: Binding<Bool> {
        Binding(get: { discussingItem != nil }, set: { if !$0 { discussingItem = nil } })
    }
}

private enum MindFacet: Hashable {
    case thoughts
    case questions
    case memories
}

// MARK: - Swiss Editorial Cards

private struct MindThoughtCard: View {
    let thought: Thought
    let action: () -> Void

    @ViewBuilder private var stageDot: some View {
        switch thought.stage {
        case .stable:
            Circle()
                .fill(ElsepageColor.facetThought)
                .frame(width: 5, height: 5)
        case .evolving:
            ZStack {
                Circle()
                    .stroke(ElsepageColor.facetThought.opacity(0.7), lineWidth: 0.9)
                Circle()
                    .fill(ElsepageColor.facetThought)
                    .scaleEffect(0.55)
            }
            .frame(width: 5, height: 5)
        case .reconsidering:
            Circle()
                .stroke(ElsepageColor.facetThought, lineWidth: 1.1)
                .frame(width: 5, height: 5)
        case .emerging:
            Circle()
                .stroke(ElsepageColor.facetThought.opacity(0.6), lineWidth: 0.9)
                .frame(width: 5, height: 5)
        case .archived:
            Circle()
                .stroke(ElsepageColor.textTertiary.opacity(0.6), lineWidth: 0.9)
                .frame(width: 5, height: 5)
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                stageDot
                    .padding(.top, 6)
                    .accessibilityHidden(true)

                // Single-layer row: statement opens in detail so multiple Hanzi
                // tiers never compete inside one journal entry.
                Text(thought.title)
                    .font(ElsepageFont.studyIndexTitle)
                    .lineSpacing(6)
                    .foregroundStyle(ElsepageColor.textPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Text(ElsepageDateFormat.compactMonthDay(thought.updatedAt))
                    .font(ElsepageFont.studyMeta)
                    .foregroundStyle(ElsepageColor.textTertiary)
                    .padding(.top, 3)
            }
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(ElsepageColor.border)
                    .frame(height: ElsepageBorder.hairline)
                    .padding(.leading, 16)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(brainStageLabel(thought.stage))，\(thought.title)，\(ElsepageDateFormat.shortDate(thought.updatedAt))")
        .accessibilityHint("打开看法详情")
    }
}

private struct MindQuestionCard: View {
    let question: Question
    let bookTitle: String?
    let action: () -> Void
    @ScaledMetric(relativeTo: .subheadline) private var questionFontSize: CGFloat = 15.5

    private var isOpenInquiry: Bool {
        question.state == .open || question.state == .exploring
    }

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(isOpenInquiry ? ElsepageColor.facetQuestion : ElsepageColor.border)
                    .frame(width: 2)
                    .padding(.vertical, 2)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 8) {
                    Text(question.question)
                        .font(.system(size: questionFontSize, weight: .regular))
                        .lineSpacing(7)
                        .foregroundStyle(ElsepageColor.textPrimary)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)

                    HStack(alignment: .center, spacing: 8) {
                        if let bookTitle {
                            Text(bookTitle)
                                .font(ElsepageFont.studyBookTitle)
                                .tracking(0.2)
                                .foregroundStyle(ElsepageColor.textTertiary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        Text(brainStateLabel(question.state))
                            .font(ElsepageFont.studyMeta)
                            .foregroundStyle(isOpenInquiry ? ElsepageColor.facetQuestion : ElsepageColor.textTertiary)
                        Text(ElsepageDateFormat.compactMonthDay(question.updatedAt))
                            .font(ElsepageFont.studyMeta)
                            .foregroundStyle(ElsepageColor.textTertiary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(ElsepageColor.border)
                    .frame(height: ElsepageBorder.hairline)
                    .padding(.leading, 14)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(question.question)，\(brainStateLabel(question.state))，\(ElsepageDateFormat.shortDate(question.updatedAt))")
        .accessibilityHint("打开问题详情")
    }
}

private struct MemoryEvidence {
    let reflectionText: String
    let book: Book?
    let locator: BookLocator?
}

private struct MemoryRow: View {
    let memory: BrainMemory
    let isExpanded: Bool
    let evidence: MemoryEvidence?
    let bookCover: (Book) -> UIImage?
    let loadBookCover: (Book) async -> Void
    let onToggleEvidence: () -> Void
    let onAccurate: () -> Void
    let onInaccurate: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    let openSource: (Book, BookLocator) -> Void

    private var isRetired: Bool { memory.state == .superseded || memory.state == .forgotten }
    private var isUserExplicit: Bool { memory.origin == .userExplicit }
    private var originShortLabel: String {
        switch memory.origin {
        case .userExplicit: "自述"
        case .derivedFromThought: "想法沉淀"
        case .agentInferred: "推断"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: onToggleEvidence) {
                HStack(alignment: .top, spacing: 10) {
                    RoundedRectangle(cornerRadius: 0.8, style: .continuous)
                        .fill(isRetired ? ElsepageColor.textTertiary.opacity(0.5) : ElsepageColor.facetMemory)
                        .frame(width: 5, height: 5)
                        .rotationEffect(.degrees(45))
                        .padding(.top, 7)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 8) {
                        Text(memory.content)
                            .font(.system(.subheadline, design: .default, weight: .regular))
                            .lineSpacing(6)
                            .strikethrough(isRetired, color: ElsepageColor.textTertiary)
                            .foregroundStyle(isRetired ? ElsepageColor.textSecondary : ElsepageColor.textPrimary)
                            .lineLimit(isExpanded ? nil : 4)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        HStack(alignment: .center, spacing: 8) {
                            if memory.state == .needsReview {
                                Text("待确认")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(ElsepageColor.facetMemory)
                            }
                            Text(originShortLabel)
                                .font(ElsepageFont.studyMeta)
                                .foregroundStyle(ElsepageColor.textTertiary)

                            confidenceDots

                            Spacer(minLength: 6)

                            Text(ElsepageDateFormat.compactMonthDay(memory.updatedAt))
                                .font(ElsepageFont.studyMeta)
                                .foregroundStyle(ElsepageColor.textTertiary)

                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(ElsepageColor.textTertiary)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .padding(.vertical, 16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // A11Y-02: 来源性质、内容、时间与置信度读作一条;操作按需展开。
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibleSummary)
            .accessibilityHint(isExpanded ? "轻点收起来源和操作" : "轻点查看来源和操作")

            if isExpanded {
                VStack(alignment: .leading, spacing: 12) {
                    actions

                    evidenceBlock
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(ElsepageColor.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(ElsepageColor.border, lineWidth: ElsepageBorder.hairline)
                }
                .padding(.bottom, 16)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(ElsepageColor.border)
                .frame(height: ElsepageBorder.hairline)
        }
    }

    private var confidenceDots: some View {
        let filled = memory.confidence.dotCount
        return HStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(index < filled ? ElsepageColor.facetMemory.opacity(0.85) : ElsepageColor.border)
                    .frame(width: 4.5, height: 4.5)
            }
        }
        .accessibilityHidden(true)
    }

    private var accessibleSummary: String {
        var parts: [String] = [memory.content]
        if memory.state == .needsReview { parts.append("待确认") }
        parts.append(isUserExplicit ? "用户明确表达" : "AI 推断")
        parts.append("置信度\(memory.confidence.displayName)")
        parts.append(ElsepageDateFormat.shortDate(memory.updatedAt))
        return parts.joined(separator: "，")
    }

    private var actions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                actionPill("准确", emphasized: true, disabled: isRetired, action: onAccurate)
                actionPill("不准确", disabled: isRetired, action: onInaccurate)
                actionPill("修改", disabled: isRetired, action: onEdit)
                Button(action: onDelete) {
                    Text("忘记")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(ElsepageColor.danger)
                        .padding(.horizontal, 12)
                        .frame(minHeight: ElsepageSpacing.touchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func actionPill(
        _ title: String,
        emphasized: Bool = false,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.medium))
                .foregroundStyle(emphasized ? ElsepageColor.accent : ElsepageColor.textPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(
                    emphasized ? ElsepageColor.accentSoft : ElsepageColor.surfaceSecondary,
                    in: Capsule()
                )
                .frame(minHeight: ElsepageSpacing.touchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? ElsepageState.disabledOpacity : 1)
    }

    @ViewBuilder private var evidenceBlock: some View {
        if let evidence {
            HStack(alignment: .top, spacing: 12) {
                if let book = evidence.book {
                    ElsepageBookCover(
                        image: bookCover(book),
                        title: book.title,
                        author: nil,
                        seed: ElsepageBookCoverMetrics.seed(for: book.id.rawValue),
                        showsShadow: true,
                        width: 28,
                        cornerRadius: 2.5
                    )
                    .task(id: book.id) { await loadBookCover(book) }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(evidence.reflectionText)
                        .font(ElsepageFont.studyQuote)
                        .lineSpacing(7)
                        .foregroundStyle(ElsepageColor.textSecondary)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                    if let locator = evidence.locator, let book = evidence.book {
                        Button {
                            openSource(book, locator)
                        } label: {
                            HStack(spacing: 4) {
                                Text("回到《\(book.title)》")
                                    .font(.footnote.weight(.medium))
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 10, weight: .semibold))
                            }
                            .foregroundStyle(ElsepageColor.accent)
                            .frame(minHeight: ElsepageSpacing.touchTarget, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, evidence.book == nil ? 12 : 0)
            .overlay(alignment: .leading) {
                if evidence.book == nil {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(ElsepageColor.accent.opacity(0.75))
                        .frame(width: 2.5)
                        .padding(.vertical, 2)
                }
            }
        } else {
            Text("暂无可回溯的来源依据")
                .font(.footnote)
                .foregroundStyle(ElsepageColor.textTertiary)
        }
    }
}

private extension MemoryConfidence {
    var displayName: String {
        switch self {
        case .high: "高"
        case .medium: "中"
        case .low: "低"
        }
    }

    var dotCount: Int {
        switch self {
        case .high: 3
        case .medium: 2
        case .low: 1
        }
    }
}

private func brainStageLabel(_ stage: ThoughtStage) -> String {
    switch stage {
    case .emerging: "萌芽"
    case .evolving: "演化中"
    case .stable: "稳定"
    case .reconsidering: "重新审视"
    case .archived: "已归档"
    }
}

private func brainStateLabel(_ state: QuestionState) -> String {
    switch state {
    case .open: "未解决"
    case .exploring: "探索中"
    case .partiallyResolved: "部分解决"
    case .resolved: "已解决"
    case .dormant: "暂放"
    }
}

// MARK: - Ex Libris Plate

/// One achievement as a 3:4 ivory stationery plate with a double classical
/// frame. Locked plates stay a quiet dashed pencil outline.
private struct ExLibrisPlate: View {
    let definition: Achievement
    let unlockedAt: Date?
    let accent: Color

    private var isUnlocked: Bool { unlockedAt != nil }

    var body: some View {
        VStack(spacing: 10) {
            Spacer(minLength: 6)
            Image(systemName: definition.systemImage)
                .font(.system(size: 25, weight: .light))
                .foregroundStyle(isUnlocked ? accent : ElsepageColor.textTertiary.opacity(0.55))
                .accessibilityHidden(true)
            Text(definition.title)
                .font(ElsepageFont.studyExLibrisTitle)
                .tracking(0.6)
                .lineSpacing(4)
                .foregroundStyle(isUnlocked ? ElsepageColor.textPrimary : ElsepageColor.textTertiary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
            if let unlockedAt {
                Text(ElsepageDateFormat.compactFullDate(unlockedAt))
                    .font(ElsepageFont.studyMeta)
                    .foregroundStyle(ElsepageColor.textTertiary)
                    .accessibilityLabel(ElsepageDateFormat.shortDate(unlockedAt))
            } else {
                Text(definition.blurb)
                    .font(.caption2)
                    .foregroundStyle(ElsepageColor.textTertiary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            Spacer(minLength: 6)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .aspectRatio(3.0 / 4.0, contentMode: .fit)
        .background {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(isUnlocked ? ElsepageColor.surface : Color.clear)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .stroke(
                    ElsepageColor.border,
                    style: StrokeStyle(lineWidth: ElsepageBorder.hairline, dash: isUnlocked ? [] : [4, 3])
                )
        }
        .overlay {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .stroke(
                    isUnlocked ? accent.opacity(0.35) : ElsepageColor.border.opacity(0.55),
                    style: StrokeStyle(lineWidth: ElsepageBorder.hairline, dash: isUnlocked ? [] : [4, 3])
                )
                .padding(4)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            isUnlocked
                ? "\(definition.title)，\(unlockedAt.map { ElsepageDateFormat.shortDate($0) } ?? "") 已收藏"
                : "\(definition.title)，尚未解锁"
        )
    }
}

// MARK: - Detail Views

/// Thought detail (brain.md §15): current statement, stage, evidence section,
/// edit, delete, and — for a `.stable` thought — 存档为记忆 (§18: archive a
/// confirmed thought as an active Memory via `derivedMemory`).
private struct BrainThoughtDetailView: View {
    let thought: Thought
    let bookCover: (Book) -> UIImage?
    let loadBookCover: (Book) async -> Void
    let evidenceLoader: () async -> [BrainEvidence]
    let revisionsLoader: () async -> [BrainItemRevision]
    let contextLoader: (BrainEvidence) async -> MemoryEvidence?
    let openSource: (Book, BookLocator) -> Void
    let canContinueThinking: Bool
    let onContinueThinking: () -> Void
    let onArchiveAsMemory: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    @State private var showsDelete = false
    @State private var evidence: [BrainEvidence] = []
    @State private var contexts: [String: MemoryEvidence] = [:]
    @State private var revisions: [BrainItemRevision] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Text(brainStageLabel(thought.stage))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(ElsepageColor.accentSoft, in: Capsule())
                            .foregroundStyle(ElsepageColor.accent)
                        Text(ElsepageDateFormat.compactFullDate(thought.updatedAt))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(ElsepageColor.textTertiary)
                            .accessibilityLabel(ElsepageDateFormat.yearMonthDay(thought.updatedAt))
                    }

                    Text(thought.title)
                        .font(ElsepageFont.studySectionTitle)
                        .tracking(0.4)
                        .lineSpacing(5)
                        .foregroundStyle(ElsepageColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(thought.statement)
                        .font(ElsepageFont.studyAssistantBody)
                        .lineSpacing(7)
                        .foregroundStyle(ElsepageColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .padding(.leading, 14)
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(ElsepageColor.accent)
                                .frame(width: 2.5)
                                .padding(.vertical, 3)
                        }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                BrainRevisionSection(revisions: revisions)

                BrainEvidenceSection(
                    heading: "来自我的阅读",
                    evidence: evidence,
                    contexts: contexts,
                    bookCover: bookCover,
                    loadBookCover: loadBookCover,
                    openSource: openSource
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(ElsepageSpacing.page)
        }
        .studyPaperCanvas()
        .navigationTitle("看法")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadEvidence() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("继续想想", action: onContinueThinking)
                    .disabled(!canContinueThinking)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if thought.stage == .stable {
                        Button("存档为记忆", action: onArchiveAsMemory)
                    }
                    Button("编辑", action: onEdit)
                    Divider()
                    Button("删除", role: .destructive) { showsDelete = true }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("更多操作")
            }
        }
        .confirmationDialog("删除这个看法？", isPresented: $showsDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive, action: onDelete)
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后无法撤销。")
        }
    }

    private func loadEvidence() async {
        evidence = await evidenceLoader()
        revisions = await revisionsLoader()
        for row in evidence {
            let key = brainEvidenceKey(row.source)
            if case .reflection = row.source, contexts[key] == nil {
                contexts[key] = await contextLoader(row)
            }
        }
    }
}

/// The thought's evolution timeline (brain.md §10, phase 18): every replaced
/// statement, newest first.
private struct BrainRevisionSection: View {
    let revisions: [BrainItemRevision]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("演进")
                .font(.footnote.weight(.medium))
                .tracking(0.6)
                .foregroundStyle(ElsepageColor.textSecondary)
                .padding(.horizontal, 2)

            if revisions.isEmpty {
                Text("看法随讨论重写时，旧版本会按时间留在这里。")
                    .font(.footnote)
                    .foregroundStyle(ElsepageColor.textTertiary)
                    .padding(.horizontal, 2)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(revisions.enumerated()), id: \.element.revision) { index, revision in
                        HStack(alignment: .top, spacing: 12) {
                            VStack(spacing: 0) {
                                Circle()
                                    .fill(index == 0 ? ElsepageColor.accent : ElsepageColor.border)
                                    .frame(width: 7, height: 7)
                                    .padding(.top, 16)
                                if index < revisions.count - 1 {
                                    Rectangle()
                                        .fill(ElsepageColor.border)
                                        .frame(width: 1)
                                        .frame(maxHeight: .infinity)
                                }
                            }
                            .frame(width: 10)
                            .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: 6) {
                                Text(revision.content)
                                    .font(ElsepageFont.studyAssistantBody)
                                    .lineSpacing(7)
                                    .foregroundStyle(ElsepageColor.textSecondary)
                                    .lineLimit(3)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(ElsepageDateFormat.compactYearMonth(revision.createdAt))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(ElsepageColor.textTertiary)
                                    .accessibilityLabel(ElsepageDateFormat.yearMonth(revision.createdAt))
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .elsepageCardSurface(radius: 12)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
        }
    }
}

/// Question detail (brain.md §16): the question, its state, and where it came
/// from. 标记已解决并关联想法 (§18) links the question to its answering thought
/// via an `addresses` relation.
private struct BrainQuestionDetailView: View {
    let question: Question
    let bookCover: (Book) -> UIImage?
    let loadBookCover: (Book) async -> Void
    let evidenceLoader: () async -> [BrainEvidence]
    let contextLoader: (BrainEvidence) async -> MemoryEvidence?
    let openSource: (Book, BookLocator) -> Void
    let canContinueThinking: Bool
    let onContinueThinking: () -> Void
    /// 可被关联为"答案"的非 archived 想法(§18 addresses)。
    let answerCandidates: [Thought]
    let onResolve: (BrainItemID) -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    @State private var showsDelete = false
    @State private var showsResolvePicker = false
    @State private var evidence: [BrainEvidence] = []
    @State private var contexts: [String: MemoryEvidence] = [:]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 8) {
                        Text(brainStateLabel(question.state))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(ElsepageColor.facetQuestion.opacity(0.12), in: Capsule())
                            .foregroundStyle(ElsepageColor.facetQuestion)
                        Text(ElsepageDateFormat.compactFullDate(question.updatedAt))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(ElsepageColor.textTertiary)
                            .accessibilityLabel(ElsepageDateFormat.yearMonthDay(question.updatedAt))
                    }

                    Text(question.question)
                        .font(ElsepageFont.studySectionTitle)
                        .tracking(0.4)
                        .lineSpacing(5)
                        .foregroundStyle(ElsepageColor.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .padding(.leading, 14)
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(ElsepageColor.facetQuestion)
                                .frame(width: 2)
                                .padding(.vertical, 3)
                        }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                BrainEvidenceSection(
                    heading: "它从哪里来",
                    evidence: evidence,
                    contexts: contexts,
                    bookCover: bookCover,
                    loadBookCover: loadBookCover,
                    openSource: openSource
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(ElsepageSpacing.page)
        }
        .studyPaperCanvas()
        .navigationTitle("问题")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadEvidence() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("继续想想", action: onContinueThinking)
                    .disabled(!canContinueThinking)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if question.state != .resolved && !answerCandidates.isEmpty {
                        Button("标记已解决") { showsResolvePicker = true }
                    }
                    Button("编辑", action: onEdit)
                    Divider()
                    Button("删除", role: .destructive) { showsDelete = true }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("更多操作")
            }
        }
        .confirmationDialog("删除这个问题？", isPresented: $showsDelete, titleVisibility: .visible) {
            Button("删除", role: .destructive, action: onDelete)
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后无法撤销。")
        }
        .confirmationDialog("这个问题已被哪个想法回答？", isPresented: $showsResolvePicker, titleVisibility: .visible) {
            ForEach(answerCandidates, id: \.id) { thought in
                Button(thought.title) { onResolve(thought.id) }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func loadEvidence() async {
        evidence = await evidenceLoader()
        for row in evidence {
            let key = brainEvidenceKey(row.source)
            if case .reflection = row.source, contexts[key] == nil {
                contexts[key] = await contextLoader(row)
            }
        }
    }
}

/// Evidence block shared by both detail pages.
private struct BrainEvidenceSection: View {
    let heading: String
    let evidence: [BrainEvidence]
    let contexts: [String: MemoryEvidence]
    let bookCover: (Book) -> UIImage?
    let loadBookCover: (Book) async -> Void
    let openSource: (Book, BookLocator) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(heading)
                .font(.footnote.weight(.medium))
                .tracking(0.6)
                .foregroundStyle(ElsepageColor.textSecondary)
                .padding(.horizontal, 2)

            if evidence.isEmpty {
                Text("来源会随讨论逐渐积累。")
                    .font(.footnote)
                    .foregroundStyle(ElsepageColor.textTertiary)
                    .padding(.horizontal, 2)
            } else {
                VStack(spacing: 10) {
                    ForEach(evidence, id: \.self) { row in
                        evidenceRow(row)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func evidenceRow(_ row: BrainEvidence) -> some View {
        let key = brainEvidenceKey(row.source)
        if let context = contexts[key] {
            HStack(alignment: .top, spacing: 12) {
                if let book = context.book {
                    ElsepageBookCover(
                        image: bookCover(book),
                        title: book.title,
                        author: nil,
                        seed: ElsepageBookCoverMetrics.seed(for: book.id.rawValue),
                        showsShadow: true,
                        width: 30,
                        cornerRadius: 3
                    )
                    .task(id: book.id) { await loadBookCover(book) }
                }

                VStack(alignment: .leading, spacing: 6) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(context.reflectionText)
                            .font(ElsepageFont.studyQuote)
                            .lineSpacing(7)
                            .foregroundStyle(ElsepageColor.textPrimary)
                            .lineLimit(4)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            if let book = context.book {
                                Text(book.title)
                                    .font(ElsepageFont.studyBookTitle)
                                    .tracking(0.2)
                                    .foregroundStyle(ElsepageColor.textSecondary)
                            }
                            Text(brainRelationLabel(row.relation))
                                .font(.caption)
                                .foregroundStyle(ElsepageColor.textTertiary)
                        }
                    }
                    .accessibilityElement(children: .combine)

                    if let book = context.book, let locator = context.locator {
                        Button {
                            openSource(book, locator)
                        } label: {
                            HStack(spacing: 4) {
                                Text("回看原文")
                                    .font(.caption.weight(.medium))
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 9, weight: .semibold))
                            }
                            .foregroundStyle(ElsepageColor.accent)
                            .frame(minHeight: ElsepageSpacing.touchTarget, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("回到《\(book.title)》原文位置")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, context.book == nil ? 12 : 0)
            .overlay(alignment: .leading) {
                if context.book == nil {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(ElsepageColor.accent.opacity(0.75))
                        .frame(width: 2.5)
                        .padding(.vertical, 2)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .elsepageCardSurface(radius: 12)
        } else if case .reflection = row.source {
            // Soft-dangling: the reflection was deleted; show nothing for it.
            EmptyView()
        } else {
            HStack(spacing: 8) {
                Text(brainSourceTypeLabel(row.source))
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(ElsepageColor.accentSoft, in: Capsule())
                    .foregroundStyle(ElsepageColor.accent)
                Text(brainRelationLabel(row.relation))
                    .font(.caption)
                    .foregroundStyle(ElsepageColor.textSecondary)
                Spacer(minLength: 4)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .elsepageCardSurface(radius: 12)
            .accessibilityElement(children: .combine)
        }
    }
}

private func brainEvidenceKey(_ source: BrainEvidenceSource) -> String {
    switch source {
    case .reflection(let id): "reflection:\(id)"
    case .bookChunk(let id): "bookChunk:\(id)"
    case .message(let id): "message:\(id)"
    }
}

private func brainSourceTypeLabel(_ source: BrainEvidenceSource) -> String {
    switch source {
    case .reflection: "反思"
    case .bookChunk: "原文"
    case .message: "对话"
    }
}

private func brainRelationLabel(_ relation: EvidenceRelation) -> String {
    switch relation {
    case .origin: "来源"
    case .supports: "支持"
    case .contradicts: "相悖"
    case .revises: "修正"
    case .raises: "引发"
    case .answers: "回应"
    }
}

/// Lightweight edit sheet for an existing Thought / Question.
private struct BrainItemEditorSheet<Stage: Hashable>: View {
    let title: String
    let textTitle: String
    @State private var text: String
    let secondaryTitle: String?
    @State private var secondaryText: String?
    let stages: [Stage]
    @State private var selectedStage: Stage
    let stageLabel: (Stage) -> String
    let onSave: (_ secondary: String?, _ text: String, _ stage: Stage) -> Void
    @Environment(\.dismiss) private var dismiss

    init(
        title: String,
        textTitle: String,
        initialText: String,
        secondaryTitle: String? = nil,
        initialSecondaryText: String? = nil,
        stages: [Stage],
        selectedStage: Stage,
        stageLabel: @escaping (Stage) -> String,
        onSave: @escaping (_ secondary: String?, _ text: String, _ stage: Stage) -> Void
    ) {
        self.title = title
        self.textTitle = textTitle
        _text = State(initialValue: initialText)
        self.secondaryTitle = secondaryTitle
        _secondaryText = State(initialValue: initialSecondaryText)
        self.stages = stages
        _selectedStage = State(initialValue: selectedStage)
        self.stageLabel = stageLabel
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                if let secondaryTitle {
                    TextField(secondaryTitle, text: Binding(
                        get: { secondaryText ?? "" },
                        set: { secondaryText = $0.isEmpty ? nil : $0 }
                    ))
                }
                TextField(textTitle, text: $text, axis: .vertical)
                    .lineLimit(3...8)
                Picker("状态", selection: $selectedStage) {
                    ForEach(stages, id: \.self) { stage in
                        Text(stageLabel(stage)).tag(stage)
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { commit() }
                }
            }
        }
    }

    private func commit() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var secondary: String?
        if secondaryTitle != nil {
            guard let trimmedSecondary = secondaryText?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                !trimmedSecondary.isEmpty else { return }
            secondary = trimmedSecondary
        }
        onSave(secondary, trimmed, selectedStage)
        dismiss()
    }
}

/// 继续想想(形态 C,phase 19):用户文字存为新反思,Agent 带着置顶的
/// brain item 流式回应。原文永远是用户的话(F9);回复沉淀在想法里。
private struct BrainDiscussionSheet: View {
    let item: BrainItem
    let runner: (String) async throws -> AsyncStream<ReaderAgentEvent>
    @State private var draft = ""
    @State private var reply = ""
    @State private var isReplying = false
    @State private var finished = false
    @State private var errorMessage: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("正在讨论")
                            .font(.caption2.weight(.medium))
                            .tracking(0.8)
                            .foregroundStyle(ElsepageColor.textTertiary)
                        Text(BrainContextProvider.titleText(of: item))
                            .font(ElsepageFont.studyQuote)
                            .lineSpacing(7)
                            .foregroundStyle(ElsepageColor.textPrimary)
                            .padding(.leading, 12)
                            .overlay(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                    .fill(ElsepageColor.accent)
                                    .frame(width: 2.5)
                                    .padding(.vertical, 2)
                            }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .elsepageCardSurface(radius: 14)

                    if !reply.isEmpty || isReplying {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("页外")
                                .font(.caption.weight(.medium))
                                .tracking(0.6)
                                .foregroundStyle(ElsepageColor.textSecondary)
                            Text(reply.isEmpty ? "…" : reply)
                                .font(ElsepageFont.studyAssistantBody)
                                .lineSpacing(7)
                                .foregroundStyle(ElsepageColor.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(ElsepageColor.surfaceSecondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(alignment: .leading) {
                            Rectangle()
                                .fill(ElsepageColor.accent)
                                .frame(width: 2)
                                .padding(.vertical, 10)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    if finished {
                        Label("已存入想法", systemImage: "checkmark.circle")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(ElsepageColor.accent)
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(ElsepageColor.danger)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(ElsepageSpacing.page)
            }
            .studyPaperCanvas()
            .navigationTitle("继续想想")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 0) {
                    Rectangle()
                        .fill(ElsepageColor.border)
                        .frame(height: ElsepageBorder.hairline)
                    HStack(alignment: .bottom, spacing: 10) {
                        TextField("写下此刻的想法…", text: $draft, axis: .vertical)
                            .lineLimit(1...4)
                            .font(.body)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(ElsepageColor.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(ElsepageColor.border, lineWidth: ElsepageBorder.hairline)
                            )
                        Button(action: submit) {
                            Image(systemName: isReplying ? "ellipsis.circle" : "arrow.up.circle.fill")
                                .font(.system(size: 26))
                                .foregroundStyle(
                                    isReplying || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                        ? ElsepageColor.textTertiary
                                        : ElsepageColor.accent
                                )
                                .frame(width: ElsepageSpacing.touchTarget, height: ElsepageSpacing.touchTarget)
                        }
                        .buttonStyle(.plain)
                        .disabled(isReplying || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityLabel("发送")
                    }
                    .padding(.horizontal, ElsepageSpacing.page)
                    .padding(.vertical, 10)
                    .background(ElsepageColor.surface)
                }
            }
        }
    }

    private func submit() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isReplying else { return }
        isReplying = true
        errorMessage = nil
        Task {
            do {
                let stream = try await runner(text)
                draft = ""
                for await event in stream {
                    switch event {
                    case .textDelta(let delta): reply += delta
                    case .completed: finished = true; isReplying = false
                    case .failed(let failure): errorMessage = String(describing: failure); isReplying = false
                    case .cancelled: isReplying = false
                    case .started, .contextPrepared, .citationsValidated, .contextDisclosed, .summaryGenerated: break
                    }
                }
            } catch {
                errorMessage = error.localizedDescription
                isReplying = false
            }
        }
    }
}
