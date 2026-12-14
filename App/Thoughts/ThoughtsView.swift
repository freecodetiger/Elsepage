import AppInfrastructure
import ContextRouting
import LibraryCore
import ReaderCore
import ReflectionCore
import SwiftUI
import UIKit

struct ThoughtsView: View {
    @Bindable var model: ThoughtsModel
    @Bindable var settings: SettingsRootModel
    let bookCover: (Book) -> UIImage?
    let loadBookCover: (Book) async -> Void
    let openSource: (Book, BookLocator) -> Void

    @State private var showsSettings = false
    @State private var showsSearch = false
    @State private var searchText = ""
    @State private var grouping: ThoughtsGrouping = .timeline
    @State private var selectedEntry: ReflectionArchiveEntry?

    init(
        model: ThoughtsModel,
        settings: SettingsRootModel,
        bookCover: @escaping (Book) -> UIImage? = { _ in nil },
        loadBookCover: @escaping (Book) async -> Void = { _ in },
        openSource: @escaping (Book, BookLocator) -> Void
    ) {
        self.model = model
        self.settings = settings
        self.bookCover = bookCover
        self.loadBookCover = loadBookCover
        self.openSource = openSource
    }

    private var visibleEntries: [ReflectionArchiveEntry] {
        ThoughtsArchiveProjection.entries(model.entries, matching: searchText, filter: .all)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ElsepageColor.canvas.ignoresSafeArea()
                contentBody
            }
            .overlay(alignment: .top) {
                floatingControls
            }
            .background(ElsepageColor.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .task { await model.reload() }
            .sheet(isPresented: $showsSettings) {
                SettingsView(model: settings)
            }
            .navigationDestination(item: $selectedEntry) { entry in
                ThoughtRecordDetailView(
                    entry: entry,
                    cover: bookCover(entry.book),
                    loadCover: { await loadBookCover(entry.book) },
                    journal: model.journalEntries.first(where: { $0.reflection.id == entry.reflection.id }),
                    makeConversation: {
                        model.makeConversation(for: entry.reflection)
                    },
                    openSource: openSource
                )
            }
            .achievementToast(model.achievements)
            .alert("暂时无法完成操作", isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } }
            )) {
                Button("好") {}
            } message: {
                Text(model.errorMessage ?? "")
            }
            .onChange(of: searchText) { selectedEntry = nil }
            .onChange(of: grouping) { selectedEntry = nil }
        }
    }

    // MARK: - Floating Liquid Glass controls

    private var floatingControls: some View {
        HStack(spacing: ElsepageSpacing.sm) {
            if showsSearch {
                ElsepageSearchField(
                    text: $searchText,
                    prompt: "搜索记录、书名或回应",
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
                        .foregroundStyle(ElsepageColor.textPrimary)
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
                Menu {
                    Picker("分组", selection: $grouping) {
                        ForEach(ThoughtsGrouping.allCases) { option in
                            Label(option.title, systemImage: option.systemImage).tag(option)
                        }
                    }
                } label: {
                    Image(systemName: grouping == .timeline ? "calendar" : "books.vertical")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(ElsepageColor.textPrimary)
                        .frame(width: ElsepageSpacing.touchTarget, height: ElsepageSpacing.touchTarget)
                        .contentShape(Circle())
                }
                .elsepageFloatingGlass(Circle())
                .accessibilityLabel("切换分组")
                .accessibilityValue(grouping.title)

                ElsepageFloatingGlassButton(systemName: "gearshape", accessibilityLabel: "设置") {
                    showsSettings = true
                }
            }
        }
        .padding(.horizontal, ElsepageSpacing.page)
        .padding(.top, 6)
    }

    // MARK: - Main content

    @ViewBuilder
    private var contentBody: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                masthead
                    .padding(.bottom, 22)

                if model.isLoading && model.entries.isEmpty {
                    ProgressView("正在整理你的记录…")
                        .tint(ElsepageColor.accent)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 110)
                } else if model.entries.isEmpty {
                    emptyRecords
                } else if visibleEntries.isEmpty {
                    searchEmptyState
                } else if grouping == .timeline {
                    timelineSections
                } else {
                    bookSections
                }
            }
            .padding(.horizontal, ElsepageSpacing.page)
            .padding(.top, 66)
            .padding(.bottom, 32)
        }
        .refreshable { await model.reload() }
    }

    private var masthead: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("想法")
                    .font(ElsepageFont.cjkPageTitle)
                    .tracking(0.5)
                    .foregroundStyle(ElsepageColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                if !visibleEntries.isEmpty {
                    Text(String(format: "%02d", visibleEntries.count))
                        .font(.footnote.weight(.regular).monospacedDigit())
                        .foregroundStyle(ElsepageColor.textTertiary)
                        .accessibilityLabel("共 \(visibleEntries.count) 条想法")
                }
            }
            Rectangle()
                .fill(ElsepageColor.border)
                .frame(height: ElsepageBorder.hairline)
        }
    }

    private var emptyRecords: some View {
        VStack(spacing: 14) {
            Image(systemName: "quote.bubble")
                .font(.system(size: 28, weight: .ultraLight))
                .foregroundStyle(ElsepageColor.textTertiary)
                .accessibilityHidden(true)
            Text("还没有留下想法")
                .font(ElsepageFont.cjkCardLead)
                .foregroundStyle(ElsepageColor.textSecondary)
            Text("合上书页后的片刻思索，会按时间沉淀在这里")
                .font(.footnote)
                .foregroundStyle(ElsepageColor.textTertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 110)
        .padding(.horizontal, 24)
    }

    private var searchEmptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 26, weight: .ultraLight))
                .foregroundStyle(ElsepageColor.textTertiary)
                .accessibilityHidden(true)
            Text("没有找到与「\(searchText)」相关的记录")
                .font(.subheadline)
                .foregroundStyle(ElsepageColor.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 96)
        .padding(.horizontal, 24)
    }

    // MARK: - Sections

    private var timelineSections: some View {
        VStack(alignment: .leading, spacing: 30) {
            ForEach(ThoughtsArchiveProjection.monthSections(visibleEntries)) { section in
                VStack(alignment: .leading, spacing: 12) {
                    sectionHeader(
                        title: ElsepageDateFormat.compactYearMonth(section.month),
                        accessibilityTitle: ElsepageDateFormat.monthTitle(section.month),
                        count: section.entries.count
                    )
                    VStack(spacing: ElsepageCJK.cardSpacing) {
                        ForEach(section.entries) { entry in
                            Button {
                                selectedEntry = entry
                            } label: {
                                ThoughtCard(
                                    entry: entry,
                                    cover: bookCover(entry.book),
                                    showsBookAnchor: true
                                )
                            }
                            .buttonStyle(.plain)
                            .task(id: entry.book.id) {
                                await loadBookCover(entry.book)
                            }
                        }
                    }
                }
            }
        }
    }

    private var bookSections: some View {
        VStack(alignment: .leading, spacing: 30) {
            ForEach(ThoughtsArchiveProjection.bookSections(visibleEntries)) { section in
                VStack(alignment: .leading, spacing: 12) {
                    bookSectionHeader(book: section.book, count: section.entries.count)
                        .task(id: section.book.id) {
                            await loadBookCover(section.book)
                        }
                    VStack(spacing: 12) {
                        ForEach(section.entries) { entry in
                            Button {
                                selectedEntry = entry
                            } label: {
                                ThoughtCard(
                                    entry: entry,
                                    cover: nil,
                                    showsBookAnchor: false
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func sectionHeader(title: String, accessibilityTitle: String, count: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.caption.weight(.medium).monospacedDigit())
                .tracking(0.6)
                .foregroundStyle(ElsepageColor.textSecondary)
                .accessibilityLabel(accessibilityTitle)
            Spacer(minLength: 8)
            Text(String(format: "%02d", count))
                .font(.caption.monospacedDigit())
                .foregroundStyle(ElsepageColor.textTertiary)
                .accessibilityLabel("\(count) 条")
        }
        .padding(.horizontal, 2)
    }

    private func bookSectionHeader(book: Book, count: Int) -> some View {
        HStack(alignment: .center, spacing: 12) {
            ElsepageBookCover(
                image: bookCover(book),
                title: book.title,
                author: nil,
                seed: ElsepageBookCoverMetrics.seed(for: book.id.rawValue),
                showsShadow: true,
                width: 34,
                cornerRadius: 3
            )
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(ElsepageColor.textPrimary)
                    .lineLimit(1)
                if let author = book.author, !author.isEmpty {
                    Text(author)
                        .font(.caption)
                        .foregroundStyle(ElsepageColor.textTertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Text(String(format: "%02d", count))
                .font(.caption.monospacedDigit())
                .foregroundStyle(ElsepageColor.textTertiary)
                .accessibilityLabel("\(count) 条")
        }
        .padding(.horizontal, 2)
    }
}

private enum ThoughtsGrouping: String, CaseIterable, Identifiable {
    case timeline
    case books

    var id: String { rawValue }
    var title: String {
        switch self {
        case .timeline: "按时间"
        case .books: "按书籍"
        }
    }
    var systemImage: String {
        switch self {
        case .timeline: "calendar"
        case .books: "books.vertical"
        }
    }
}

// MARK: - Editorial Index Card

private struct ThoughtCard: View {
    let entry: ReflectionArchiveEntry
    let cover: UIImage?
    let showsBookAnchor: Bool

    private var summaryText: String {
        entry.summary?.text ?? Self.fallbackSummary(entry.reflection.displayText)
    }

    private var hasAgentReply: Bool {
        entry.derivedAgentResponse != nil
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            if showsBookAnchor {
                ElsepageBookCover(
                    image: cover,
                    title: entry.book.title,
                    author: nil,
                    seed: ElsepageBookCoverMetrics.seed(for: entry.book.id.rawValue),
                    showsShadow: true,
                    width: 38,
                    cornerRadius: 3.5
                )
            }

            VStack(alignment: .leading, spacing: 12) {
                Text(summaryText)
                    .font(ElsepageFont.cjkCardLead)
                    .lineSpacing(ElsepageCJK.leadLineSpacing)
                    .foregroundStyle(ElsepageColor.textPrimary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)

                metaRow
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, showsBookAnchor ? 0 : 12)
            .overlay(alignment: .leading) {
                if !showsBookAnchor {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(hasAgentReply ? ElsepageColor.accent.opacity(0.75) : ElsepageColor.border)
                        .frame(width: 2.5)
                        .padding(.vertical, 2)
                }
            }
        }
        .padding(ElsepageCJK.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .elsepageCardSurface(radius: 14)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibleCardLabel)
        .accessibilityHint("打开这条阅读记录")
    }

    private var accessibleCardLabel: String {
        let date = ElsepageDateFormat.shortDate(entry.reflection.createdAt)
        if showsBookAnchor {
            return "\(entry.book.title)，\(date)，\(summaryText)"
        }
        return "\(date)，\(summaryText)"
    }

    private var metaRow: some View {
        HStack(alignment: .center, spacing: 6) {
            if showsBookAnchor {
                Text(entry.book.title)
                    .font(ElsepageFont.cjkMeta)
                    .foregroundStyle(ElsepageColor.textTertiary)
                    .lineLimit(1)
                Text("·")
                    .font(ElsepageFont.cjkMeta)
                    .foregroundStyle(ElsepageColor.textTertiary)
            }
            Text(ElsepageDateFormat.compactMonthDay(entry.reflection.createdAt))
                .font(ElsepageFont.cjkMeta.monospacedDigit())
                .foregroundStyle(ElsepageColor.textTertiary)

            Spacer(minLength: 6)

            if !entry.connections.isEmpty {
                HStack(spacing: 3) {
                    Image(systemName: "link")
                        .font(.system(size: 10, weight: .semibold))
                    Text("\(entry.connections.count)")
                        .font(.caption2.monospacedDigit())
                }
                .foregroundStyle(ElsepageColor.accent)
                .accessibilityLabel("关联 \(entry.connections.count) 条过往想法")
            }

            if hasAgentReply {
                Circle()
                    .fill(ElsepageColor.accent.opacity(0.78))
                    .frame(width: 5, height: 5)
                    .accessibilityHidden(true)
            }
        }
    }

    private static func fallbackSummary(_ text: String) -> String {
        let normalized = text
            .replacingOccurrences(of: "\n", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        guard !normalized.isEmpty else { return "还没有概要" }
        if normalized.count <= ReflectionSummary.maximumCharacterCount {
            return normalized
        }
        let sentence = normalized.split(whereSeparator: { "。！？!?".contains($0) }).first.map(String.init)
        if let sentence, !sentence.isEmpty, sentence.count <= ReflectionSummary.maximumCharacterCount {
            return sentence + "。"
        }
        return String(normalized.prefix(ReflectionSummary.maximumCharacterCount - 1)) + "…"
    }
}

// MARK: - Detail View

private struct ThoughtRecordDetailView: View {
    let entry: ReflectionArchiveEntry
    let cover: UIImage?
    let loadCover: () async -> Void
    let journal: JournalEntry?
    let makeConversation: () -> ReflectionConversationModel
    let openSource: (Book, BookLocator) -> Void

    @State private var conversation: ReflectionConversationModel?
    @Environment(\.dismiss) private var dismiss

    private var recordExtras: AnyView? {
        guard let journal,
              !journal.whatIThink.isEmpty || !journal.questions.isEmpty else {
            return nil
        }
        return AnyView(ThoughtRecordExtras(journal: journal))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ElsepageColor.canvas.ignoresSafeArea()

            Group {
                if let conversation {
                    ReflectionConversationView(
                        model: conversation,
                        header: AnyView(
                            ThoughtRecordHeader(entry: entry, cover: cover)
                                .padding(.top, 56)
                        ),
                        recordExtras: recordExtras,
                        rootTextOverride: entry.reflection.originalText,
                        showsInlineProvenance: true,
                        openCitation: { evidence in
                            guard evidence.bookID == entry.book.id,
                                  let locator = evidence.locator else { return }
                            openSource(entry.book, locator)
                        },
                        contextualStrings: speechContextualStrings(for: entry.book),
                        onConversationDeleted: { dismiss() }
                    )
                } else {
                    ProgressView()
                        .tint(ElsepageColor.accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .task {
                            if conversation == nil {
                                conversation = makeConversation()
                            }
                        }
                }
            }

            ElsepageFloatingGlassButton(
                systemName: "chevron.left",
                accessibilityLabel: "返回想法列表"
            ) {
                dismiss()
            }
            .padding(.leading, ElsepageSpacing.page)
            .padding(.top, 6)
        }
        .toolbar(.hidden, for: .navigationBar)
        .task(id: entry.book.id) {
            await loadCover()
        }
    }
}

private struct ThoughtRecordHeader: View {
    let entry: ReflectionArchiveEntry
    let cover: UIImage?

    private var summaryText: String {
        entry.summary?.text ?? Self.fallbackSummary(entry.reflection.displayText)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 12) {
                ElsepageBookCover(
                    image: cover,
                    title: entry.book.title,
                    author: nil,
                    seed: ElsepageBookCoverMetrics.seed(for: entry.book.id.rawValue),
                    showsShadow: true,
                    width: 38,
                    cornerRadius: 3.5
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.book.title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(ElsepageColor.textPrimary)
                        .lineLimit(1)
                    Text(ElsepageDateFormat.compactFullDate(entry.reflection.createdAt))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(ElsepageColor.textTertiary)
                        .accessibilityLabel(ElsepageDateFormat.yearMonthDay(entry.reflection.createdAt))
                }
                Spacer(minLength: 0)
            }

            Text(summaryText)
                .font(.system(.title3, design: .default, weight: .regular))
                .lineSpacing(ElsepageCJK.leadLineSpacing)
                .foregroundStyle(ElsepageColor.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 14)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(ElsepageColor.accent)
                        .frame(width: 2.5)
                        .padding(.vertical, 3)
                }

            Rectangle()
                .fill(ElsepageColor.border)
                .frame(height: ElsepageBorder.hairline)
        }
        .padding(.bottom, 4)
    }

    private static func fallbackSummary(_ text: String) -> String {
        let normalized = text
            .replacingOccurrences(of: "\n", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        guard !normalized.isEmpty else { return "还没有概要" }
        if normalized.count <= ReflectionSummary.maximumCharacterCount {
            return normalized
        }
        return String(normalized.prefix(ReflectionSummary.maximumCharacterCount - 1)) + "…"
    }
}

private struct ThoughtRecordExtras: View {
    let journal: JournalEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("这次留下")
                .font(.caption2.weight(.medium))
                .tracking(1.0)
                .foregroundStyle(ElsepageColor.textTertiary)

            if !journal.whatIThink.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("想法")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(ElsepageColor.textSecondary)
                    ForEach(journal.whatIThink.prefix(3), id: \.id) { thought in
                        HStack(alignment: .top, spacing: 10) {
                            Circle()
                                .fill(ElsepageColor.accent)
                                .frame(width: 5, height: 5)
                                .padding(.top, 8)
                                .accessibilityHidden(true)
                            Text(thought.thought)
                                .font(.subheadline)
                                .lineSpacing(4)
                                .foregroundStyle(ElsepageColor.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            if !journal.whatIThink.isEmpty && !journal.questions.isEmpty {
                Rectangle()
                    .fill(ElsepageColor.border)
                    .frame(height: ElsepageBorder.hairline)
            }

            if !journal.questions.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("问题")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(ElsepageColor.textSecondary)
                    ForEach(journal.questions.prefix(2)) { question in
                        HStack(alignment: .top, spacing: 10) {
                            RoundedRectangle(cornerRadius: 1, style: .continuous)
                                .fill(ElsepageColor.accent.opacity(0.7))
                                .frame(width: 2, height: 14)
                                .padding(.top, 3)
                                .accessibilityHidden(true)
                            Text(question.text)
                                .font(.subheadline)
                                .lineSpacing(4)
                                .foregroundStyle(ElsepageColor.textPrimary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .elsepageCardSurface(radius: 14)
    }
}
