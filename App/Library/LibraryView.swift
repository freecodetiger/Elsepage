import AchievementCore
import AppInfrastructure
import LibraryCore
import ReadingSessionCore
import ReflectionCore
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var model: LibraryModel
    @Bindable var settings: SettingsRootModel
    let achievements: AchievementModel?
    @State private var nextActionModel: LibraryNextActionModel
    @State private var importing = false
    @State private var showsSettings = false
    @State private var shelfFocusID: BookID?
    @State private var shelfRowMoving = false
    @State private var showsSearch = false
    @State private var readerSelection: ReaderSelection?
    @State private var reflection: SessionReflectionModel?
    @State private var presentedReflectionSessionID: ReadingSessionID?
    @State private var didSaveReflectionInSheet = false
    @Binding private var importRequest: Bool
    /// Tells `AppShell` that the pushed reader owns the screen. The shell's
    /// custom glass bar is a `safeAreaInset` on the TabView, so it cannot see
    /// this navigation destination by itself.
    @Binding private var readerVisible: Bool
    @Namespace private var shelfTransitionNamespace
    @Namespace private var gridTransitionNamespace

    private enum ShelfSection: Hashable {
        case shelf, grid
    }

    private struct ReaderSelection: Hashable {
        let book: Book
        let section: ShelfSection
    }

    init(
        model: LibraryModel,
        settings: SettingsRootModel,
        achievements: AchievementModel? = nil,
        importRequest: Binding<Bool> = .constant(false),
        readerVisible: Binding<Bool> = .constant(false)
    ) {
        self.model = model
        self.settings = settings
        self.achievements = achievements
        _importRequest = importRequest
        _readerVisible = readerVisible
        _nextActionModel = State(initialValue: LibraryNextActionModel(library: model))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.elsepageBackground.ignoresSafeArea()
                if model.books.isEmpty { emptyLibrary } else { bookList(model) }
            }
            .overlay(alignment: .top) {
                floatingShelfControls
            }
            .background(Color.elsepageBackground.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .fileImporter(isPresented: $importing, allowedContentTypes: [UTType.epub], allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let url = urls.first {
                    Task {
                        _ = await model.importBook(url)
                        await nextActionModel.reload()
                    }
                }
            }
            .sheet(isPresented: $showsSettings) {
                SettingsView(model: settings)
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
            .navigationDestination(item: $readerSelection) { selection in
                let book = selection.book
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
                        namespace: selection.section == .shelf ? shelfTransitionNamespace : gridTransitionNamespace
                    )
                )
            }
            .onChange(of: readerSelection) { previous, selection in
                readerVisible = selection != nil
                if selection == nil, previous?.section == .grid { shelfFocusID = nil }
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
                // A11Y-03: AA label on the accent fill in both color schemes.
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

    private var isSearching: Bool {
        !model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func bookList(_ model: LibraryModel) -> some View {
        GeometryReader { proxy in
            if isSearching {
                ScrollView {
                    searchResults(model, width: proxy.size.width)
                }
                .defaultScrollAnchor(.top, for: .initialOffset)
            } else {
                shelfViewport(model, size: proxy.size)
            }
        }
    }

    private func shelfViewport(_ model: LibraryModel, size: CGSize) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    collapsedShelf(model, width: size.width, height: size.height) {
                        scrollShelf(to: .grid, using: proxy)
                    }
                    .id(ShelfSection.shelf)

                    if model.books.count > 1 {
                        expandedShelf(model, width: size.width) {
                            scrollShelf(to: .shelf, using: proxy)
                        }
                        .id(ShelfSection.grid)
                    }
                }
            }
            .defaultScrollAnchor(.top, for: .initialOffset)
            .accessibilityIdentifier("library.shelf.vertical")
        }
    }

    private func scrollShelf(to section: ShelfSection, using proxy: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.4)) {
            proxy.scrollTo(section, anchor: .top)
        }
    }

    // MARK: - Collapsed shelf

    @ViewBuilder
    private func collapsedShelf(
        _ model: LibraryModel,
        width: CGFloat,
        height: CGFloat,
        showGrid: @escaping () -> Void
    ) -> some View {
        let books = model.visibleBooks
        let currentID = model.currentBook?.id
        let focusIndex = books.firstIndex { $0.id == shelfFocusID }
            ?? books.firstIndex { $0.id == currentID }
        let stageWidth = min(420, max(0, width - 2 * ElsepageTheme.Spacing.pageInset))

        VStack(spacing: 0) {
            if let focusIndex, stageWidth > 0 {
                // Favor larger artwork: frame the centered cover generously with
                // one crisp spine beside it plus a glimpse of the next volume.
                let sideCapacity = stageWidth >= 260 ? 1 : 0
                let sideCount = min(sideCapacity, books.count / 2)
                let sideWidth = sideCount > 0
                    ? CGFloat(sideCount) * LibraryShelfRow.slotWidth + LibraryShelfRow.coverGap
                    : 0
                let edgePeek: CGFloat = sideCount > 0 && books.count > sideCount + 1 ? 24 : 0
                let coverWidth = min(
                    dynamicTypeSize.isAccessibilitySize ? 132 : 210,
                    stageWidth - 2 * (sideWidth + edgePeek)
                )

                LibraryShelfRow(
                    books: books,
                    focusIndex: focusIndex,
                    focusedID: $shelfFocusID,
                    isMoving: $shelfRowMoving,
                    width: stageWidth,
                    coverWidth: coverWidth,
                    model: model,
                    namespace: shelfTransitionNamespace,
                    open: openShelfBook,
                    accessibilityLabel: accessibilityLabel(for:)
                )

                if books.count > 1 {
                    shelfRuler(count: books.count, focusIndex: focusIndex)
                        .padding(.top, 2)
                        .padding(.bottom, 18)
                }

                shelfDetails(books[focusIndex])
                    .padding(.horizontal, ElsepageSpacing.page)
            }
            if books.count > 1 {
                allBooksButton(bookCount: books.count, action: showGrid)
                    .padding(.horizontal, ElsepageSpacing.page)
                    .padding(.top, 24)
            }
        }
        .padding(.top, min(84, max(66, height * 0.09)))
        .padding(.bottom, 148)
        .frame(maxWidth: .infinity)
    }

    private func openShelfBook(_ book: Book) {
        guard !shelfRowMoving else { return }
        shelfFocusID = book.id
        Haptics.bookPulled()
        readerSelection = ReaderSelection(book: book, section: .shelf)
    }

    /// Swiss precision tick ruler echoing the active book index under the 3D shelf.
    private func shelfRuler(count: Int, focusIndex: Int) -> some View {
        let maxTicks = 12
        let visibleCount = min(count, maxTicks)
        let activeTick: Int = {
            guard count > maxTicks else { return focusIndex }
            let fraction = Double(focusIndex) / Double(max(1, count - 1))
            return Int((fraction * Double(visibleCount - 1)).rounded())
        }()

        return HStack(spacing: 5) {
            ForEach(0..<visibleCount, id: \.self) { index in
                Capsule()
                    .fill(index == activeTick ? ElsepageColor.accent : ElsepageColor.border)
                    .frame(width: index == activeTick ? 18 : 5, height: 3)
            }
        }
        .animation(ElsepageMotion.interactive(reduceMotion: reduceMotion), value: activeTick)
        .accessibilityHidden(true)
    }

    /// Minimal image-first typography: a single airy serif title, plus a quiet
    /// progress rail and numeral only once reading has begun (zero status text).
    private func shelfDetails(_ book: Book) -> some View {
        let progress = model.progress(for: book) ?? 0
        let pendingBook = nextActionModel.pendingReflection?.book

        return VStack(spacing: 0) {
            Button {
                openShelfBook(book)
            } label: {
                VStack(spacing: 12) {
                    Text(book.title)
                        .font(.system(.title3, design: .serif, weight: .medium))
                        .tracking(1.0)
                        .foregroundStyle(ElsepageColor.textPrimary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)

                    if progress > 0 {
                        HStack(spacing: 10) {
                            progressLine(progress)
                                .frame(width: 112)
                            Text(progressPercentText(progress))
                                .font(.caption.weight(.medium))
                                .monospacedDigit()
                                .foregroundStyle(ElsepageColor.accent)
                        }
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 54, alignment: .top)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)

            if let pendingBook, pendingBook.id == book.id || pendingBook.id == model.currentBook?.id {
                pendingReflectionCapsule(for: pendingBook, matchesFocus: pendingBook.id == book.id)
                    .padding(.top, 10)
            }
        }
    }

    private func progressPercentText(_ progress: Double) -> String {
        "\(Int((progress * 100).rounded()))%"
    }

    private func pendingReflectionCapsule(for pendingBook: Book, matchesFocus: Bool) -> some View {
        Button(action: presentReflection) {
            HStack(spacing: 6) {
                Image(systemName: "square.and.pencil")
                    .font(.caption.weight(.semibold))
                Text(matchesFocus ? "记下刚才的想法" : "补写《\(pendingBook.title)》的想法")
                    .font(.footnote.weight(.medium))
                    .tracking(0.4)
                    .lineLimit(1)
                Image(systemName: "arrow.right")
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(ElsepageColor.accent)
            .padding(.horizontal, 14)
            .frame(minHeight: 40)
            .background(ElsepageColor.accentSoft, in: Capsule())
            .overlay {
                Capsule()
                    .stroke(ElsepageColor.accent.opacity(0.24), lineWidth: ElsepageBorder.hairline)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(matchesFocus ? "补写上一次阅读的想法" : "补写《\(pendingBook.title)》的想法")
    }

    /// Quiet, wordless visual chevron cue into the cover gallery below.
    private func allBooksButton(bookCount: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "chevron.compact.down")
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(ElsepageColor.textTertiary.opacity(0.75))
                .frame(width: 56, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("全部书籍")
        .accessibilityValue("\(bookCount) 本书")
        .accessibilityHint("滚动到书籍网格")
    }

    // MARK: - Expanded shelf

    @ViewBuilder
    private func expandedShelf(
        _ model: LibraryModel,
        width: CGFloat,
        showShelf: @escaping () -> Void
    ) -> some View {
        let gridBooks = model.visibleBooks

        VStack(alignment: .leading, spacing: 0) {
            // Single clean hairline leading into sort and back-to-top controls;
            // no duplicate section title below the "全部书籍" scroll cue.
            HStack(spacing: 0) {
                Rectangle()
                    .fill(ElsepageColor.border.opacity(0.75))
                    .frame(height: ElsepageBorder.hairline)
                sortMenu
                backToShelfButton(action: showShelf)
            }
            .padding(.leading, ElsepageSpacing.page)
            .padding(.trailing, 8)
            .padding(.top, 8)
            .padding(.bottom, 2)

            bookGrid(gridBooks, width: width)
                .padding(.bottom, 88)
        }
    }

    @ViewBuilder
    private func searchResults(_ model: LibraryModel, width: CGFloat) -> some View {
        if model.visibleBooks.isEmpty {
            ContentUnavailableView.search(text: model.searchQuery)
                .frame(maxWidth: .infinity, minHeight: 260)
                .padding(.horizontal, ElsepageTheme.Spacing.pageInset)
                .padding(.top, 64)
        } else {
            bookGrid(model.visibleBooks, width: width)
                .padding(.top, 64)
        }
    }

    private var sortMenu: some View {
        Menu {
            Picker("排序", selection: $model.sortOrder) {
                ForEach(LibrarySortOrder.allCases) { order in
                    Text(order.title).tag(order)
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.elsepageTextSecondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("排序")
        .accessibilityValue(model.sortOrder.title)
    }

    private func backToShelfButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "chevron.up")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.elsepageTextSecondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("返回书架顶部")
    }

    // MARK: - Floating top glass controls & shared pieces

    /// Two independent floating Liquid Glass buttons (search on the left,
    /// settings on the right) mirroring the floating bottom glass bar so the
    /// scroll view owns the entire top of the screen.
    private var floatingShelfControls: some View {
        HStack(spacing: ElsepageSpacing.sm) {
            if showsSearch {
                ElsepageSearchField(
                    text: $model.searchQuery,
                    prompt: "搜索书名或作者",
                    autoFocus: true,
                    showsBackground: false
                )
                .shelfFloatingGlass(Capsule())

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
                .shelfFloatingGlass(Circle())
                .accessibilityLabel("结束搜索")
            } else {
                floatingGlassIcon("magnifyingglass", label: "搜索") {
                    withAnimation(.snappy(duration: 0.2)) { showsSearch = true }
                }
                Spacer(minLength: 0)
                floatingGlassIcon("gearshape", label: "设置") { showsSettings = true }
            }
        }
        .padding(.horizontal, ElsepageSpacing.page)
        .padding(.top, 6)
    }

    private func floatingGlassIcon(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(ElsepageColor.textPrimary)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .shelfFloatingGlass(Circle())
        .accessibilityLabel(label)
    }

    private func progressLine(_ progress: Double) -> some View {
        let clamped = max(0, min(1, progress))
        return GeometryReader { proxy in
            Capsule()
                .fill(ElsepageColor.surfaceSecondary)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(ElsepageColor.accent)
                        .frame(width: proxy.size.width * clamped)
                }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }

    private func bookGrid(_ books: [Book], width: CGFloat) -> some View {
        LibraryGridView(
            books: books,
            cover: { model.cover(for: $0) },
            progress: { model.progress(for: $0) },
            transitionNamespace: gridTransitionNamespace,
            openBook: { readerSelection = ReaderSelection(book: $0, section: .grid) },
            loadCover: { await model.loadCover(for: $0) },
            requestDelete: { model.pendingDeletion = $0 },
            onSwap: { model.swapBooks($0, with: $1) },
            onDragChange: { model.isDraggingBook = $0 },
            trashZone: model.trashZoneFrame,
            moveBook: { model.moveBook($0.id, by: $1) },
            accessibilityLabel: { accessibilityLabel(for: $0) },
            containerWidth: width
        )
    }

    private func accessibilityLabel(for book: Book) -> String {
        LibraryBookAccessibility.label(
            title: book.title,
            author: book.author,
            statsLine: model.statsLine(for: book),
            progress: model.progress(for: book)
        )
    }

    /// Presents the reflection the reader offered at the end of a session and
    /// the user has not written yet. Closing it without saving skips this
    /// session for the current run only; the card returns on the next launch.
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

/// The cover-to-reader zoom source. The shelf only attaches it to the centered book.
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

/// Applies native iOS 26 Liquid Glass (with material & Reduce Transparency
/// fallbacks) to the shelf's floating search and settings buttons.
private struct ShelfFloatingGlass<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(ElsepageColor.surface, in: shape)
                .overlay(shape.stroke(ElsepageColor.border, lineWidth: ElsepageBorder.hairline))
        } else if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(ElsepageColor.border.opacity(0.6), lineWidth: ElsepageBorder.hairline))
                .shadow(color: Color.black.opacity(0.08), radius: 10, y: 3)
        }
    }
}

private extension View {
    func shelfFloatingGlass<S: Shape>(_ shape: S) -> some View {
        modifier(ShelfFloatingGlass(shape: shape))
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
