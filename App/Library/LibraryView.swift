import AchievementCore
import AppInfrastructure
import LibraryCore
import ReadingSessionCore
import ReflectionCore
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var model: LibraryModel
    @Bindable var settings: SettingsRootModel
    let achievements: AchievementModel?
    @State private var nextActionModel: LibraryNextActionModel
    @State private var importing = false
    @State private var showsSettings = false
    @State private var showsSearch = false
    @State private var focusedSelection: FocusedBookSelection?
    @State private var readerSelection: Book?
    @State private var bookToMove: Book?
    @State private var reflection: SessionReflectionModel?
    @State private var presentedReflectionSessionID: ReadingSessionID?
    @State private var didSaveReflectionInSheet = false
    @State private var lastViewportWidth: Double = 402
    @Binding private var importRequest: Bool
    /// Tells `AppShell` that the pushed reader owns the screen.
    @Binding private var readerVisible: Bool
    /// Continuous optical-focus progress `[0, 1]` shared with `AppShell` so the
    /// bottom glass bar fades smoothly in lockstep with the blurring bookcase.
    @Binding private var focusProgress: CGFloat
    @Namespace private var shelfTransitionNamespace

    private struct FocusedBookSelection: Identifiable, Equatable {
        let book: Book
        let sourceFrame: CGRect
        var id: BookID { book.id }
    }

    init(
        model: LibraryModel,
        settings: SettingsRootModel,
        achievements: AchievementModel? = nil,
        importRequest: Binding<Bool> = .constant(false),
        readerVisible: Binding<Bool> = .constant(false),
        focusProgress: Binding<CGFloat> = .constant(0)
    ) {
        self.model = model
        self.settings = settings
        self.achievements = achievements
        _importRequest = importRequest
        _readerVisible = readerVisible
        _focusProgress = focusProgress
        _nextActionModel = State(initialValue: LibraryNextActionModel(library: model))
    }

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        NavigationStack {
            ZStack {
                ShelfWoodPalette.bookcaseWall(dark: isDark).ignoresSafeArea()
                if model.books.isEmpty {
                    emptyLibrary
                } else {
                    bookcaseStage
                }
            }
            .overlay(alignment: .top) {
                floatingShelfControls
                    .opacity(Double(max(0, 1 - focusProgress)))
                    .offset(y: -8 * focusProgress)
                    .allowsHitTesting(focusProgress < 0.05)
            }
            .background(ShelfWoodPalette.bookcaseWall(dark: isDark).ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .fileImporter(isPresented: $importing, allowedContentTypes: [UTType.epub], allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let url = urls.first {
                    // Close focus overlay so the newly shelved book scrolls cleanly into view.
                    focusedSelection = nil
                    focusProgress = 0
                    Task {
                        _ = await model.importBook(url)
                        await nextActionModel.reload()
                    }
                }
            }
            .sheet(isPresented: $showsSettings) {
                SettingsView(model: settings)
            }
            .sheet(item: $bookToMove) { book in
                MoveBookTierSheet(
                    book: book,
                    model: model,
                    usableRowWidth: BookSpineMetrics.usableRowWidth(forViewportWidth: lastViewportWidth)
                )
            }
            .sheet(item: $reflection) { reflection in
                SessionReflectionSheet(model: reflection) { _ in
                    didSaveReflectionInSheet = true
                    Task {
                        await model.reload()
                        await nextActionModel.reload()
                    }
                }
            }
            .onChange(of: reflection?.id) { _, currentID in
                guard currentID == nil, let sessionID = presentedReflectionSessionID else { return }
                presentedReflectionSessionID = nil
                defer { didSaveReflectionInSheet = false }
                if !didSaveReflectionInSheet {
                    nextActionModel.dismissReflectionPrompt(for: sessionID)
                    Task { await nextActionModel.reload() }
                }
            }
            .navigationDestination(item: $readerSelection) { book in
                ReaderScreen(
                    model: model.readerModel(for: book),
                    openingCover: model.cover(for: book),
                    onOpenSettings: { showsSettings = true }
                ) {
                    Task {
                        await model.reload()
                        await nextActionModel.reload()
                    }
                }
                .modifier(
                    BookZoomNavigationTransition(
                        sourceID: book.id,
                        namespace: shelfTransitionNamespace
                    )
                )
            }
            .onChange(of: readerSelection) { previous, current in
                readerVisible = current != nil
                guard current == nil, let closedBook = previous else { return }
                Task {
                    await model.reload()
                    await nextActionModel.reload()
                    if nextActionModel.pendingReflection?.book.id == closedBook.id {
                        // Keep focused cover open so the user immediately sees the reflection prompt.
                        if focusedSelection?.book.id != closedBook.id {
                            focusedSelection = FocusedBookSelection(book: closedBook, sourceFrame: .zero)
                            focusProgress = 1
                        }
                    } else {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.24)) {
                            focusedSelection = nil
                            focusProgress = 0
                        }
                    }
                }
            }
            .alert("导入失败", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) { Button("好") {} } message: { Text(model.errorMessage ?? "") }
            .alert("这本书已经在书库中", isPresented: Binding(get: { model.duplicateTitle != nil }, set: { if !$0 { model.duplicateTitle = nil } })) { Button("好") {} } message: { Text(model.duplicateTitle ?? "") }
            .alert("从书架移除这本书？", isPresented: Binding(
                get: { model.pendingDeletion != nil },
                set: { if !$0 { model.pendingDeletion = nil } }
            )) {
                Button("取消", role: .cancel) { model.pendingDeletion = nil }
                Button("移除", role: .destructive) {
                    guard let book = model.pendingDeletion else { return }
                    model.pendingDeletion = nil
                    if focusedSelection?.book.id == book.id {
                        focusedSelection = nil
                        focusProgress = 0
                    }
                    Task { await model.delete(book) }
                }
            } message: {
                Text("会删除本机 EPUB、阅读位置、全部标注，以及这本书的阅读会话、反思与 AI 对话，无法恢复。")
            }
            .safeAreaInset(edge: .bottom) {
                if model.isImporting { importStatus }
            }
            .task {
                await model.reload()
                await nextActionModel.reload()
            }
            .onChange(of: importRequest) { _, requested in
                guard requested else { return }
                importing = true
                importRequest = false
            }
            .onAppear {
                guard importRequest else { return }
                importing = true
                importRequest = false
            }
        }
    }

    // MARK: - Main Bookcase Stage

    private var isSearching: Bool {
        !model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var bookcaseStage: some View {
        GeometryReader { proxy in
            ZStack {
                if isSearching {
                    searchResults(model)
                        .padding(.top, proxy.safeAreaInsets.top)
                } else {
                    Bookcase3DSceneView(
                        model: model,
                        focusedBookID: focusedSelection?.book.id,
                        viewportSize: proxy.size,
                        onSelectBook: { book, frame in
                            model.clearHighlight()
                            focusedSelection = FocusedBookSelection(book: book, sourceFrame: frame)
                        }
                    )
                    .scaleEffect(1 - 0.04 * focusProgress)
                    .blur(radius: focusProgress > 0.005 ? 16 * focusProgress : 0)
                    .allowsHitTesting(focusedSelection == nil)
                    .accessibilityHidden(focusedSelection != nil)

                    if let pending = nextActionModel.pendingReflection,
                       focusedSelection == nil {
                        VStack {
                            Spacer()
                            Button(action: presentReflection) {
                                HStack(spacing: 8) {
                                    Image(systemName: "square.and.pencil")
                                        .font(.caption.weight(.medium))
                                    Text("记下《\(pending.book.title)》刚才的想法")
                                        .font(.system(size: 13, weight: .regular))
                                        .lineLimit(1)
                                    Image(systemName: "arrow.right")
                                        .font(.caption2.weight(.medium))
                                }
                                .foregroundStyle(ElsepageColor.textPrimary)
                                .padding(.horizontal, 16)
                                .frame(minHeight: ElsepageSpacing.touchTarget)
                                .elsepageFloatingGlass(Capsule())
                            }
                            .buttonStyle(.plain)
                            .padding(.bottom, 108)
                        }
                        .opacity(Double(max(0, 1 - focusProgress)))
                        .allowsHitTesting(focusProgress < 0.05)
                    }
                }

                if let focused = focusedSelection {
                    let latestBook = model.booksByID[focused.book.id] ?? focused.book
                    FocusedBookOverlay(
                        book: latestBook,
                        coverImage: model.cover(for: latestBook),
                        progress: model.progress(for: latestBook) ?? 0,
                        sourceFrame: focused.sourceFrame,
                        viewportSize: proxy.size,
                        namespace: shelfTransitionNamespace,
                        hasPendingReflection: nextActionModel.pendingReflection?.book.id == latestBook.id,
                        focusProgress: $focusProgress,
                        onOpenReader: {
                            readerSelection = latestBook
                        },
                        onDismissComplete: {
                            focusedSelection = nil
                            focusProgress = 0
                        },
                        onPresentReflection: presentReflection,
                        onRequestMoveSheet: {
                            bookToMove = latestBook
                        },
                        onRequestDelete: {
                            model.pendingDeletion = latestBook
                        }
                    )
                    .id(focused.book.id)
                    .zIndex(10)
                }
            }
            .onAppear {
                lastViewportWidth = Double(proxy.size.width)
            }
            .onChange(of: proxy.size.width) { _, newWidth in
                lastViewportWidth = Double(newWidth)
            }
        }
        .ignoresSafeArea()
    }

    // MARK: - Search Results (Locates Book Directly on the Bookcase)

    @ViewBuilder
    private func searchResults(_ model: LibraryModel) -> some View {
        let matches = model.visibleBooks
        if matches.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 26, weight: .ultraLight))
                    .foregroundStyle(ElsepageColor.textTertiary)
                    .accessibilityHidden(true)
                Text("没有找到与「\(model.searchQuery)」相关的书籍")
                    .font(.subheadline)
                    .foregroundStyle(ElsepageColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.horizontal, 24)
            .padding(.top, 140)
        } else {
            ScrollView {
                LazyVStack(spacing: 14) {
                    ForEach(matches) { book in
                        searchResultRow(book)
                    }
                }
                .padding(.horizontal, ElsepageSpacing.page)
                .padding(.top, 76)
                .padding(.bottom, 120)
            }
        }
    }

    private func searchResultRow(_ book: Book) -> some View {
        let rowIdx = model.rowIndex(for: book.id)
        let progress = model.progress(for: book) ?? 0

        return Button {
            locateBookFromSearch(book)
        } label: {
            HStack(spacing: 14) {
                ElsepageBookCover(
                    image: model.cover(for: book),
                    title: book.title,
                    author: book.author,
                    seed: ElsepageBookCoverMetrics.seed(for: book.id.rawValue),
                    showsShadow: false,
                    width: 42,
                    cornerRadius: 4
                )

                VStack(alignment: .leading, spacing: 5) {
                    Text(book.title)
                        .font(.system(.callout, design: .default, weight: .regular))
                        .foregroundStyle(ElsepageColor.textPrimary)
                        .lineLimit(2)

                    HStack(spacing: 8) {
                        if let author = book.author, !author.isEmpty {
                            Text(author)
                                .font(.caption)
                                .foregroundStyle(ElsepageColor.textSecondary)
                                .lineLimit(1)
                        }
                        if let rowIdx {
                            Text("第 \(rowIdx + 1) 层")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(ElsepageColor.accent)
                        }
                        if progress > 0 {
                            Text("\(Int((progress * 100).rounded()))%")
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(ElsepageColor.textTertiary)
                        }
                    }
                }

                Spacer(minLength: 8)

                Image(systemName: "scope")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(ElsepageColor.textTertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(ElsepageColor.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(ElsepageColor.border.opacity(0.7), lineWidth: ElsepageBorder.hairline)
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                locateBookFromSearch(book)
            } label: {
                Label("在书架上定位", systemImage: "scope")
            }
            Button {
                withAnimation(.snappy(duration: 0.2)) {
                    showsSearch = false
                    model.searchQuery = ""
                }
                readerSelection = book
            } label: {
                Label(progress > 0 ? "继续阅读" : "开始阅读", systemImage: "book.pages")
            }
            Button {
                bookToMove = book
            } label: {
                Label("移至其他书架层", systemImage: "books.vertical")
            }
            Divider()
            Button(role: .destructive) {
                model.pendingDeletion = book
            } label: {
                Label("从书架移除", systemImage: "trash")
            }
        }
        .task(id: book.id) {
            await model.loadCover(for: book)
        }
        .accessibilityLabel("\(book.title)\(rowIdx.map { "，位于第 \($0 + 1) 层" } ?? "")")
        .accessibilityHint("轻点在书架上定位这本书")
    }

    private func locateBookFromSearch(_ book: Book) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
            showsSearch = false
            model.searchQuery = ""
        }
        // Trigger locate right after the bookcase view is back on screen.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            model.locateBook(book.id, reason: .searchLocated)
        }
    }

    // MARK: - Empty Library & Import Status

    private var emptyLibrary: some View {
        VStack(spacing: ElsepageTheme.Spacing.large) {
            Image(systemName: "books.vertical")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.elsepageInteractive)
                .accessibilityHidden(true)
            VStack(spacing: ElsepageTheme.Spacing.small) {
                Text("带一本书进来")
                    .font(ElsepageTheme.Typography.emptyStateTitle)
                Text("从“文件”导入无 DRM 的 EPUB。\n没有网络或 AI，也可以安静地读完它。")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Button("导入 EPUB") { importing = true }
                .buttonStyle(.borderedProminent)
                .tint(.elsepageInteractive)
                .foregroundStyle(Color.elsepageOnInteractive)
                .disabled(model.isImporting)
        }
        .padding(ElsepageTheme.Spacing.xLarge)
    }

    private var importStatus: some View {
        HStack(spacing: ElsepageTheme.Spacing.small) {
            ProgressView()
            Text("正在导入 EPUB…").font(.subheadline.weight(.medium))
        }
        .padding(.horizontal, ElsepageTheme.Spacing.medium)
        .padding(.vertical, ElsepageTheme.Spacing.small)
        .background(Color.elsepageSurface, in: Capsule())
        .overlay(Capsule().stroke(Color.elsepageBorder))
        .padding(.bottom, ElsepageTheme.Spacing.small)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Floating Top Glass Controls

    /// Two independent floating Liquid Glass buttons (search on the left,
    /// settings on the right). No automatic sort control: the bookcase preserves
    /// the reader's persistent manual physical arrangement.
    private var floatingShelfControls: some View {
        HStack(spacing: ElsepageSpacing.sm) {
            if showsSearch {
                ElsepageSearchField(
                    text: $model.searchQuery,
                    prompt: "搜索书名或作者，定位到书架",
                    autoFocus: true,
                    showsBackground: false
                )
                .elsepageFloatingGlass(Capsule())

                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        showsSearch = false
                        model.searchQuery = ""
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(ElsepageColor.textPrimary)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .elsepageFloatingGlass(Circle())
                .accessibilityLabel("结束搜索")
            } else {
                ElsepageFloatingGlassButton(systemName: "magnifyingglass", accessibilityLabel: "搜索并定位书籍") {
                    withAnimation(.snappy(duration: 0.2)) { showsSearch = true }
                }
                Spacer(minLength: 0)
                ElsepageFloatingGlassButton(systemName: "gearshape", accessibilityLabel: "设置") {
                    showsSettings = true
                }
            }
        }
        .padding(.horizontal, ElsepageSpacing.page)
        .padding(.top, 6)
    }

    // MARK: - Pending Reflection

    private func presentReflection() {
        guard let pending = nextActionModel.pendingReflection,
              let locator = pending.session.endLocator else { return }
        didSaveReflectionInSheet = false
        presentedReflectionSessionID = pending.session.id
        reflection = SessionReflectionModel(
            book: pending.book,
            summary: SessionEndingSummary(session: pending.session),
            locator: locator,
            reflectionRepository: model.reflectionRepository,
            readerAgent: model.readerAgent,
            makePolishService: model.makePolishService,
            achievements: achievements,
            recordAgentDiscussion: { sessionID in
                try? await model.sessionService.recordAgentDiscussion(id: sessionID)
            }
        )
    }
}

/// Accessible & menu-driven sheet for moving a book to the rightmost slot of any
/// bookcase tier (or opening a new bottom tier), enforcing the exact same physical
/// width capacity rule as drag-and-drop.
private struct MoveBookTierSheet: View {
    @Environment(\.dismiss) private var dismiss

    let book: Book
    @Bindable var model: LibraryModel
    let usableRowWidth: Double

    @State private var fullRowFeedback: Int?

    var body: some View {
        let layout = model.bookcaseLayout
        let currentRow = layout.rowIndex(of: book.id)
        let lookup = model.booksByID

        NavigationStack {
            List {
                Section {
                    ForEach(Array(layout.rows.enumerated()), id: \.offset) { rowIndex, bookIDs in
                        let isCurrent = rowIndex == currentRow
                        let canFit = isCurrent || layout.canFit(
                            book,
                            inRow: rowIndex,
                            booksByID: lookup,
                            usableRowWidth: usableRowWidth
                        )
                        Button {
                            if isCurrent {
                                dismiss()
                            } else if canFit {
                                let result = model.moveBook(book.id, toRow: rowIndex, usableWidth: usableRowWidth)
                                if case .moved = result {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    model.locateBook(book.id, reason: .searchLocated)
                                    dismiss()
                                }
                            } else {
                                UINotificationFeedbackGenerator().notificationOccurred(.warning)
                                fullRowFeedback = rowIndex
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("第 \(rowIndex + 1) 层")
                                        .font(.body)
                                        .foregroundStyle(ElsepageColor.textPrimary)
                                    Text("\(bookIDs.count) 本书")
                                        .font(.caption)
                                        .monospacedDigit()
                                        .foregroundStyle(ElsepageColor.textSecondary)
                                }
                                Spacer()
                                if isCurrent {
                                    Text("当前所在层")
                                        .font(.caption)
                                        .foregroundStyle(ElsepageColor.textTertiary)
                                } else if !canFit {
                                    Text("这一层放不下")
                                        .font(.caption)
                                        .foregroundStyle(ElsepageColor.textSecondary)
                                } else {
                                    Text("放到最右")
                                        .font(.caption)
                                        .foregroundStyle(ElsepageColor.accent)
                                }
                            }
                            .opacity(canFit ? 1 : 0.55)
                        }
                    }

                    Button {
                        let target = layout.rows.count
                        let result = model.moveBook(book.id, toRow: target, usableWidth: usableRowWidth)
                        if case .moved = result {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            model.locateBook(book.id, reason: .searchLocated)
                        }
                        dismiss()
                    } label: {
                        Label("放到新的一层（第 \(layout.rows.count + 1) 层）", systemImage: "plus")
                            .foregroundStyle(ElsepageColor.accent)
                    }
                } header: {
                    Text("将《\(book.title)》移至")
                } footer: {
                    if let fullRow = fullRowFeedback {
                        Text("第 \(fullRow + 1) 层的剩余宽度放不下这本书，可选择其他层或新建一层。")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(ElsepageColor.canvas)
            .navigationTitle("调整书架层位")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

/// The cover-to-reader zoom source attached to the focused cover.
struct ZoomSource<ID: Hashable>: ViewModifier {
    let id: ID
    let namespace: Namespace.ID
    var active = true
    var cornerRadius = ElsepageBookCoverMetrics.cornerRadius

    func body(content: Content) -> some View {
        if active {
            content.matchedTransitionSource(id: id, in: namespace) { source in
                source
                    .clipShape(
                        RoundedRectangle(
                            cornerRadius: cornerRadius,
                            style: .continuous
                        )
                    )
                    .shadow(
                        color: ElsepageBookCoverMetrics.shadowColor,
                        radius: ElsepageBookCoverMetrics.shadowRadius,
                        y: ElsepageBookCoverMetrics.shadowY
                    )
            }
        } else {
            content
        }
    }
}

/// Applies the native zoom to the reader unless Reduce Motion is enabled.
private struct BookZoomNavigationTransition<ID: Hashable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let sourceID: ID
    let namespace: Namespace.ID

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content.navigationTransition(.zoom(sourceID: sourceID, in: namespace))
        }
    }
}
