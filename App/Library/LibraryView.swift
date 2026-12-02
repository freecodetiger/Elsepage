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
    /// Expanding the shelf changes its layout in place.
    @State private var isExpanded = false
    @State private var shelfExpansion: CGFloat = 0
    @State private var shelfPanActive = false
    @State private var gridAtTop = true
    @State private var collapsedCoverFrame: ShelfCoverFrame?
    @State private var expandedCoverFrame: ShelfCoverFrame?
    @State private var shelfFocusID: BookID?
    @State private var shelfRowMoving = false
    /// True only once the expand/collapse animation has settled. The
    /// cover-to-reader zoom source renders its own copy of a cover, and that
    /// copy animates on its own when the source is attached or removed — which
    /// smears across the shelf transition. It stays off until the shelf is still.
    @State private var shelfSettled = true
    @State private var showsSearch = false
    @State private var selectedBook: Book?
    @State private var reflection: SessionReflectionModel?
    @State private var presentedReflectionSessionID: ReadingSessionID?
    @State private var didSaveReflectionInSheet = false
    @Binding private var importRequest: Bool
    /// Tells `AppShell` that the pushed reader owns the screen. The shell's
    /// custom glass bar is a `safeAreaInset` on the TabView, so it cannot see
    /// this navigation destination by itself.
    @Binding private var readerVisible: Bool
    @Namespace private var bookTransitionNamespace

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
            VStack(spacing: 0) {
                shelfHeader
                ZStack {
                    Color.elsepageBackground.ignoresSafeArea()
                    if model.books.isEmpty { emptyLibrary } else { bookList(model) }
                }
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
            .navigationDestination(item: $selectedBook) { book in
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
                        namespace: bookTransitionNamespace
                    )
                )
            }
            .onChange(of: selectedBook) { _, book in
                readerVisible = book != nil
                if book == nil, isExpanded || isSearching { shelfFocusID = nil }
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
        let progress = shelfExpansion
        let travel = reduceMotion ? 0 : ShelfModeMotion.travel
        let focused = model.books.first { $0.id == shelfFocusID } ?? model.currentBook
        let cover = movingCover(for: focused, in: size)

        return ZStack(alignment: .top) {
            if isExpanded || !shelfSettled {
                ScrollView {
                    expandedShelf(model, width: size.width, trackedBookID: focused?.id, hiddenBookID: cover?.book.id)
                }
                .coordinateSpace(name: ShelfModeSpace.expanded)
                .defaultScrollAnchor(.top, for: .initialOffset)
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentOffset.y + geometry.contentInsets.top <= 1
                } action: { _, atTop in
                    gridAtTop = atTop
                }
                .opacity(progress * (2 - progress))
                .offset(y: travel * (1 - progress))
                .allowsHitTesting(shelfSettled && isExpanded)
                .accessibilityHidden(!shelfSettled || !isExpanded)
            }

            if !isExpanded || !shelfSettled {
                ScrollView {
                    collapsedShelf(model, width: size.width, height: size.height, hideCover: cover != nil)
                }
                .coordinateSpace(name: ShelfModeSpace.collapsed)
                .defaultScrollAnchor(.top, for: .initialOffset)
                .scrollBounceBehavior(.always, axes: .vertical)
                .opacity(1 - progress)
                .offset(y: -travel * 0.52 * progress)
                .allowsHitTesting(shelfSettled && !isExpanded)
                .accessibilityHidden(!shelfSettled || isExpanded)
            }

            if let cover {
                coverDuringTransition(cover, progress: progress, travel: travel)
            }
        }
        // Limit both scroll views to the actual viewport, even while they overlap.
        .frame(width: size.width, height: size.height, alignment: .top)
        .clipped()
        .contentShape(Rectangle())
        .gesture(ShelfModePan(
            expanded: isExpanded,
            canStart: shelfSettled && !shelfRowMoving && !model.isDraggingBook
                && (isExpanded ? gridAtTop : model.books.count > 1),
            begin: beginShelfPan,
            change: updateShelfPan,
            end: endShelfPan,
            cancel: cancelShelfPan
        ))
    }

    private func movingCover(for book: Book?, in size: CGSize) -> ShelfMovingCover? {
        guard !shelfSettled, !reduceMotion, let book,
              let collapsedCoverFrame, collapsedCoverFrame.bookID == book.id,
              let expandedCoverFrame, expandedCoverFrame.bookID == book.id,
              CGRect(origin: .zero, size: size).intersects(expandedCoverFrame.rect) else { return nil }
        return ShelfMovingCover(book: book, collapsed: collapsedCoverFrame.rect, expanded: expandedCoverFrame.rect)
    }

    private func coverDuringTransition(_ cover: ShelfMovingCover, progress: CGFloat, travel: CGFloat) -> some View {
        let start = cover.collapsed
        let end = cover.expanded
        let width = start.width + (end.width - start.width) * progress
        let overlapLift = travel * 0.08 * progress * (1 - progress) * 4

        return ElsepageBookCover(
            image: model.cover(for: cover.book),
            title: cover.book.title,
            author: cover.book.author,
            seed: Int(cover.book.id.rawValue.uuid.0),
            width: width,
            cornerRadius: 3 + (ElsepageBookCoverMetrics.cornerRadius - 3) * progress
        )
        .position(
            x: start.midX + (end.midX - start.midX) * progress,
            y: start.midY + (end.midY - start.midY) * progress - overlapLift
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: - Collapsed shelf

    @ViewBuilder
    private func collapsedShelf(_ model: LibraryModel, width: CGFloat, height: CGFloat, hideCover: Bool) -> some View {
        let books = model.visibleBooks
        let currentID = model.currentBook?.id
        let focusIndex = books.firstIndex { $0.id == shelfFocusID }
            ?? books.firstIndex { $0.id == currentID }
        let stageWidth = min(420, max(0, width - 2 * ElsepageTheme.Spacing.pageInset))

        VStack(spacing: 0) {
            if let focusIndex, stageWidth > 0 {
                let sideCapacity = stageWidth >= 340 ? 2 : (stageWidth >= 220 ? 1 : 0)
                let sideCount = min(sideCapacity, books.count / 2)
                let sideWidth = sideCount > 0
                    ? CGFloat(sideCount) * LibraryShelfRow.slotWidth + LibraryShelfRow.coverGap
                    : 0
                // Leave a glimpse of the next spine when the row extends past the visible slots.
                let edgePeek: CGFloat = sideCount > 0 && books.count > sideCount + 1 ? 10 : 0
                let coverWidth = min(
                    dynamicTypeSize.isAccessibilitySize ? 132 : 180,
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
                    namespace: bookTransitionNamespace,
                    zoomEnabled: shelfSettled && !isExpanded,
                    hideFocusedCover: hideCover,
                    open: openShelfBook,
                    accessibilityLabel: accessibilityLabel(for:)
                )
                .onGeometryChange(for: ShelfCoverFrame.self) { proxy in
                    let row = proxy.frame(in: .named(ShelfModeSpace.collapsed))
                    return ShelfCoverFrame(
                        bookID: books[focusIndex].id,
                        rect: CGRect(
                            x: row.midX - coverWidth / 2,
                            y: row.minY,
                            width: coverWidth,
                            height: coverWidth / ElsepageBookCoverMetrics.aspectRatio
                        )
                    )
                } action: { collapsedCoverFrame = $0 }
                shelfDetails(books[focusIndex], coverWidth: coverWidth)
                    .padding(.horizontal, ElsepageTheme.Spacing.pageInset)
            }
            if books.count > 1 {
                expandShelfButton(bookCount: books.count)
                    .padding(.horizontal, ElsepageTheme.Spacing.pageInset)
                    .padding(.top, 24)
            }
        }
        .padding(.top, min(56, max(16, height * 0.08)))
        .padding(.bottom, ElsepageTheme.Spacing.large)
        .frame(maxWidth: .infinity, minHeight: max(0, height), alignment: .top)
    }

    private func openShelfBook(_ book: Book) {
        guard !shelfRowMoving else { return }
        shelfFocusID = book.id
        Haptics.bookPulled()
        selectedBook = book
    }

    private func shelfDetails(_ book: Book, coverWidth: CGFloat) -> some View {
        let progress = model.progress(for: book) ?? 0
        let pendingBook = nextActionModel.pendingReflection?.book

        return VStack(spacing: 0) {
            Button {
                openShelfBook(book)
            } label: {
                VStack(spacing: 0) {
                    Text(book.title)
                        .font(.system(.title2, design: .serif, weight: .semibold))
                        .foregroundStyle(Color.elsepageTextPrimary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2, reservesSpace: true)

                    Text(authorName(book))
                        .font(.subheadline)
                        .foregroundStyle(Color.elsepageTextSecondary)
                        .lineLimit(1)
                        .padding(.top, 4)

                    progressLine(progress, width: coverWidth)
                        .padding(.top, 22)

                    Text(progressText(progress))
                        .font(.footnote.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(Color.elsepageTextTertiary)
                        .padding(.top, 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)

            if let pendingBook, pendingBook.id == book.id || pendingBook.id == model.currentBook?.id {
                Group {
                    if pendingBook.id == book.id {
                        reflectionButton
                    } else {
                        Button(action: presentReflection) {
                            Label("补写《\(pendingBook.title)》的想法", systemImage: "square.and.pencil")
                                .font(.subheadline)
                                .lineLimit(2)
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 12)
            }
        }
    }

    private func expandShelfButton(bookCount: Int) -> some View {
        Button {
            toggleShelf(to: true)
        } label: {
            HStack(spacing: 8) {
                Text("全部书籍")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Color.elsepageTextSecondary)

                Image(systemName: "chevron.up")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.elsepageTextTertiary)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("全部书籍")
        .accessibilityValue("\(bookCount) 本书")
        .accessibilityHint("展开书籍网格")
    }

    // MARK: - Expanded shelf

    @ViewBuilder
    private func expandedShelf(
        _ model: LibraryModel,
        width: CGFloat,
        trackedBookID: BookID?,
        hiddenBookID: BookID?
    ) -> some View {
        let current = model.currentBook
        let gridBooks = current.map { book in
            model.visibleBooks.filter { $0.id != book.id }
        } ?? model.visibleBooks

        VStack(alignment: .leading, spacing: 0) {
            if let current {
                expandedCurrentRow(current, trackCover: current.id == trackedBookID, hideCover: current.id == hiddenBookID)
                    .padding(.horizontal, ElsepageTheme.Spacing.pageInset)
            }

            // A hairline runs from the gutter to the two icon controls; no
            // section title, no count as a sentence.
            HStack(spacing: 0) {
                Rectangle()
                    .fill(Color.elsepageBorder.opacity(0.7))
                    .frame(height: 0.5)
                sortMenu
                collapseButton
            }
            .padding(.leading, ElsepageTheme.Spacing.pageInset)
            .padding(.trailing, 8)
            .padding(.top, 26)
            .padding(.bottom, 2)

            bookGrid(gridBooks, width: width, trackedBookID: trackedBookID, hiddenBookID: hiddenBookID)
        }
        .padding(.top, 4)
    }

    /// The hero, folded into one quiet line so it anchors the expanded shelf
    /// without competing with the grid.
    private func expandedCurrentRow(_ book: Book, trackCover: Bool, hideCover: Bool) -> some View {
        let progress = model.progress(for: book) ?? 0
        let showsReflection = nextActionModel.pendingReflection?.book.id == book.id

        return HStack(spacing: 14) {
            Button {
                Haptics.bookPulled()
                selectedBook = book
            } label: {
                HStack(spacing: 14) {
                    ElsepageBookCover(
                        image: model.cover(for: book),
                        title: book.title,
                        author: book.author,
                        seed: Int(book.id.rawValue.uuid.0),
                        showsShadow: false,
                        width: 52
                    )
                    .modifier(ZoomSource(id: book.id, namespace: bookTransitionNamespace, active: shelfSettled && isExpanded))
                    .shadow(color: ElsepageBookCoverMetrics.shadowColor, radius: 4, y: 2)
                    .opacity(hideCover ? 0 : 1)
                    .onGeometryChange(for: CGRect?.self) { proxy in
                        if trackCover {
                            return proxy.frame(in: .named(ShelfModeSpace.expanded))
                        }
                        return nil
                    } action: { frame in
                        if let frame { recordExpandedCover(book.id, frame: frame) }
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        Text(book.title)
                            .font(.system(.subheadline, design: .serif, weight: .semibold))
                            .foregroundStyle(Color.elsepageTextPrimary)
                            .lineLimit(1)
                        progressLine(progress, width: 104)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityLabel(for: book))
            .accessibilityHint("打开并继续阅读")
            .task(id: book.id) { await model.loadCover(for: book) }

            Spacer(minLength: 8)

            if showsReflection {
                reflectionButton
            } else {
                Text(progressText(progress))
                    .font(.footnote.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(Color.elsepageTextTertiary)
            }
        }
    }

    @ViewBuilder
    private func searchResults(_ model: LibraryModel, width: CGFloat) -> some View {
        if model.visibleBooks.isEmpty {
            ContentUnavailableView.search(text: model.searchQuery)
                .frame(maxWidth: .infinity, minHeight: 260)
                .padding(.horizontal, ElsepageTheme.Spacing.pageInset)
        } else {
            bookGrid(model.visibleBooks, width: width)
                .padding(.top, 4)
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

    private var collapseButton: some View {
        Button {
            toggleShelf(to: false)
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.elsepageTextSecondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("收拢书架")
    }

    // MARK: - Header & shared pieces

    /// A wordless top bar: search, then settings. The tab bar's icon already
    /// names the screen, so the shelf leads with the book itself.
    private var shelfHeader: some View {
        HStack(spacing: ElsepageTheme.Spacing.small) {
            if showsSearch {
                ElsepageSearchField(text: $model.searchQuery, prompt: "搜索书名或作者", autoFocus: true)
                Button {
                    withAnimation(.snappy(duration: 0.2)) {
                        showsSearch = false
                        model.searchQuery = ""
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.elsepageTextSecondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("结束搜索")
            } else {
                headerIcon("magnifyingglass", label: "搜索") {
                    withAnimation(.snappy(duration: 0.2)) { showsSearch = true }
                }
                Spacer(minLength: 0)
                headerIcon("gearshape", label: "设置") { showsSettings = true }
            }
        }
        .padding(.horizontal, ElsepageTheme.Spacing.pageInset)
        .padding(.top, 4)
        .padding(.bottom, 6)
        .frame(minHeight: 52)
    }

    private func headerIcon(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.elsepageTextSecondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func progressLine(_ progress: Double, width: CGFloat) -> some View {
        Capsule()
            .fill(Color.elsepageBorder)
            .frame(width: width, height: 2)
            .overlay(alignment: .leading) {
                Capsule()
                    .fill(Color.elsepageTextPrimary)
                    .frame(width: width * max(0, min(1, progress)), height: 2)
            }
            .accessibilityHidden(true)
    }

    private func progressText(_ progress: Double) -> String {
        guard progress > 0 else { return "未开始" }
        return "\(Int((progress * 100).rounded()))%"
    }

    private var reflectionButton: some View {
        Button {
            presentReflection()
        } label: {
            Image(systemName: "square.and.pencil")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.elsepageTextPrimary)
                .frame(width: 44, height: 44)
                .background(Color.elsepageSurface, in: Circle())
                .overlay(Circle().stroke(Color.elsepageBorder, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("补写上一次阅读的想法")
    }

    private func beginShelfPan() {
        guard shelfSettled else { return }
        shelfPanActive = true
        beginShelfTransition()
    }

    private func updateShelfPan(_ distance: CGFloat) {
        guard shelfPanActive, !reduceMotion else { return }
        let progress = ShelfModeMotion.progress(distance: distance)
        shelfExpansion = isExpanded ? 1 - progress : progress
    }

    private func endShelfPan(_ distance: CGFloat, velocity: CGFloat) {
        guard shelfPanActive else { return }
        shelfPanActive = false
        let commits = ShelfModeMotion.commits(distance: distance, velocity: velocity)
        let progressVelocity = (isExpanded ? -velocity : velocity) / ShelfModeMotion.travel
        settleShelf(expanded: commits ? !isExpanded : isExpanded, progressVelocity: progressVelocity)
    }

    private func cancelShelfPan() {
        guard shelfPanActive else { return }
        shelfPanActive = false
        settleShelf(expanded: isExpanded)
    }

    private func toggleShelf(to expanded: Bool) {
        guard shelfSettled, expanded != isExpanded else { return }
        beginShelfTransition()
        settleShelf(expanded: expanded)
    }

    private func beginShelfTransition() {
        if isExpanded {
            collapsedCoverFrame = nil
        } else {
            expandedCoverFrame = nil
            gridAtTop = true
        }
        shelfSettled = false
    }

    private func settleShelf(expanded: Bool, progressVelocity: CGFloat = 0) {
        let target: CGFloat = expanded ? 1 : 0
        let remaining = target - shelfExpansion
        let initialVelocity = abs(remaining) > 0.01 ? min(5, max(0, progressVelocity / remaining)) : 0
        let animation: Animation? = reduceMotion || abs(remaining) <= 0.01
            ? nil
            : .interpolatingSpring(duration: 0.34, bounce: 0, initialVelocity: Double(initialVelocity))

        withAnimation(animation, completionCriteria: .removed) {
            shelfExpansion = target
        } completion: {
            isExpanded = expanded
            shelfSettled = true
        }
    }

    private func recordExpandedCover(_ bookID: BookID, frame: CGRect) {
        expandedCoverFrame = ShelfCoverFrame(bookID: bookID, rect: frame)
    }

    private func bookGrid(
        _ books: [Book],
        width: CGFloat,
        trackedBookID: BookID? = nil,
        hiddenBookID: BookID? = nil
    ) -> some View {
        LibraryGridView(
            books: books,
            cover: { model.cover(for: $0) },
            progress: { model.progress(for: $0) },
            transitionNamespace: bookTransitionNamespace,
            zoomActive: shelfSettled && isExpanded,
            openBook: { selectedBook = $0 },
            loadCover: { await model.loadCover(for: $0) },
            requestDelete: { model.pendingDeletion = $0 },
            onSwap: { model.swapBooks($0, with: $1) },
            onDragChange: { model.isDraggingBook = $0 },
            trashZone: model.trashZoneFrame,
            moveBook: { model.moveBook($0.id, by: $1) },
            accessibilityLabel: { accessibilityLabel(for: $0) },
            containerWidth: width,
            trackedCoverID: trackedBookID,
            hiddenCoverID: hiddenBookID,
            onCoverFrame: recordExpandedCover
        )
    }

    private func authorName(_ book: Book) -> String {
        guard let author = book.author?.trimmingCharacters(in: .whitespacesAndNewlines),
              !author.isEmpty else { return "未知作者" }
        return author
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

/// Applies the native iOS 18 zoom transition to the Reader destination.
/// Reduce Motion keeps the normal navigation transition instead.
/// The cover-to-reader zoom source, attached only while the shelf is still.
/// During the expand/collapse crossfade its rendered copy would otherwise
/// drift between the two fading states.
struct ZoomSource<ID: Hashable>: ViewModifier {
    let id: ID
    let namespace: Namespace.ID
    let active: Bool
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

enum ShelfModeSpace {
    case collapsed, expanded
}

private struct ShelfCoverFrame: Equatable {
    let bookID: BookID
    let rect: CGRect
}

private struct ShelfMovingCover {
    let book: Book
    let collapsed: CGRect
    let expanded: CGRect
}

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
