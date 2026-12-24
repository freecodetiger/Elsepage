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
    @State private var idlePickup = PickupInput()
    @State private var returnAfterReading = false
    @State private var turning = false
    @Environment(\.colorScheme) private var spreadScheme
    @State private var paperOpacity = 0.0
    @State private var paperColor = Color.clear
    @State private var readerSelection: Book?
    @State private var bookToCustomize: Book?
    @State private var bookToMove: Book?
    @State private var isDragging3DBook = false
    @State private var dragWarningBanner: String?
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

    private struct FocusedBookSelection: Identifiable {
        let book: Book
        let input: PickupInput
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

    @MainActor private func animateBook(_ input: PickupInput, closing: Bool) async {
        let start = CACurrentMediaTime()
        while focusedSelection?.input === input {
            let t = min(1, Float((CACurrentMediaTime() - start) / (closing ? 0.83 : 1.0)))
            input.opening = closing ? 1 - t : t
            // Use the same curve in both directions, including interrupted frames.
            let u = min(1, max(0, (Double(input.opening) - 0.61) / 0.37))
            let alpha = u * u * (3 - 2 * u)
            if paperOpacity != alpha { paperOpacity = alpha }
            if t >= 1 { break }
            try? await Task.sleep(for: .milliseconds(8))
        }
        if closing { turning = false }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ShelfWoodPalette.bookcaseWall(dark: isDark).ignoresSafeArea()
                if model.books.isEmpty {
                    if model.hasLoaded {
                        emptyLibrary
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .studyPaperCanvas()
                    }
                } else {
                    bookcaseStage
                }
            }
            .overlay(alignment: .top) {
                floatingShelfControls
            }
            .overlay(alignment: .top) {
                if let warning = dragWarningBanner {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.circle")
                            .font(.caption.weight(.medium))
                        Text(warning)
                            .font(.system(size: 13, weight: .regular))
                    }
                    .foregroundStyle(ElsepageColor.textPrimary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .elsepageFloatingGlass(Capsule())
                    .padding(.top, 10)
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    .allowsHitTesting(false)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: dragWarningBanner)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: isDragging3DBook)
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
            .sheet(item: $bookToCustomize) { book in
                BookSpineCustomizeSheet(book: book, model: model)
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
            // A full-screen cover, not a NavigationStack push: pushing made the
            // reader participate in the system interactive-pop gesture, so a
            // horizontal page-turn swipe from the left edge dragged the whole
            // reader away like a sheet. The zoom transition still runs from the
            // matched focused cover.
            .overlay {
                if turning {
                    paperColor.ignoresSafeArea().opacity(paperOpacity).transaction { $0.animation = nil }
                    if let book = readerSelection {
                        ReaderScreen(model: model.readerModel(for: book), fromSpread: true,
                                     closeSpread: { readerSelection = nil }, onPaperChange: { paperColor = $0 }, settings: settings) {
                            Task {
                                await model.reload()
                                await nextActionModel.reload()
                            }
                        }
                        .transition(.identity)
                    }
                }
            }
            .fullScreenCover(item: Binding<Book?>(
                get: { turning ? nil : readerSelection },
                set: { if !turning { readerSelection = $0 } }
            )) { book in
                ReaderScreen(
                    model: model.readerModel(for: book),
                    openingCover: model.cover(for: book),
                    fromSpread: turning,
                    settings: settings
                ) {
                    Task {
                        await model.reload()
                        await nextActionModel.reload()
                    }
                }
            }
            .onChange(of: readerSelection) { previous, current in
                readerVisible = current != nil
                guard current == nil, let closedBook = previous else { return }
                if turning, let input = focusedSelection?.input {
                    Task { await animateBook(input, closing: true) }
                }
                let previousInput = focusedSelection?.input
                Task {
                    await model.reload()
                    await nextActionModel.reload()
                    guard readerSelection == nil, previousInput === focusedSelection?.input,
                          previousInput?.returning != true else { return }
                    if nextActionModel.pendingReflection?.book.id == closedBook.id
                        || nextActionModel.hasPendingDraft(for: closedBook.id) {
                        // Keep focused cover open so the user immediately sees the reflection prompt.
                        if focusedSelection?.book.id != closedBook.id {
                            focus(closedBook)
                            focusProgress = 1
                        }
                    } else if focusedSelection?.id == closedBook.id {
                        returnAfterReading = false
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
                await model.reloadIfNeeded()
                await nextActionModel.reloadIfNeeded()
            }
            .onAppear {
                Perf.shared.event("tab.appear library")
            }
            .onDisappear {
                Perf.shared.event("tab.disappear library")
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

    private func focus(_ book: Book) {
        let input = PickupInput()
        let selection = $focusedSelection
        let progress = $focusProgress
        input.onReturned = { [weak input] in
            guard let input, selection.wrappedValue?.input === input else { return }
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            selection.wrappedValue = nil
            withAnimation(.easeOut(duration: 0.10)) { progress.wrappedValue = 0 }
        }
        returnAfterReading = false
        focusedSelection = FocusedBookSelection(book: book, input: input)
    }

    private var bookcaseStage: some View {
        GeometryReader { proxy in
            let fullScreenSize = CGSize(
                width: proxy.size.width + proxy.safeAreaInsets.leading + proxy.safeAreaInsets.trailing,
                height: proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
            )
            ZStack {
                if isSearching {
                    searchResults(model)
                } else {
                    Bookcase3DSceneView(
                        model: model,
                        layoutSnapshot: model.bookcaseLayout,
                        coverColorsSnapshot: model.coverColorPresets,
                        appearancesSnapshot: model.spineAppearances,
                        progressSnapshot: model.readingProgress,
                        highlightToken: model.highlightedBook?.token,
                        focusedBookID: focusedSelection?.book.id,
                        pickupInput: focusedSelection?.input ?? idlePickup,
                        isPaused: readerSelection != nil,
                        viewportSize: fullScreenSize,
                        onSelectBook: { book in
                            model.clearHighlight()
                            focus(book)
                        },
                        onDragStateChange: { dragging, warning in
                            isDragging3DBook = dragging
                            dragWarningBanner = warning
                            model.isDraggingBook = dragging
                        }
                    )
                    .ignoresSafeArea()
                    .allowsHitTesting(focusedSelection == nil)
                    .accessibilityHidden(focusedSelection != nil)

                    if focusedSelection == nil,
                       let draftBook = nextActionModel.pendingDraft.flatMap({ draft in
                           model.books.first { $0.id == draft.bookID }
                       }) ?? nextActionModel.pendingReflection?.book {
                        let isDraft = nextActionModel.hasPendingDraft(for: draftBook.id)
                        VStack {
                            Spacer()
                            Button(action: presentReflection) {
                                HStack(spacing: 8) {
                                    Image(systemName: isDraft ? "waveform" : "square.and.pencil")
                                        .font(.caption.weight(.medium))
                                    Text(isDraft ? "继续《\(draftBook.title)》未完的想法" : "记下《\(draftBook.title)》刚才的想法")
                                        .font(.system(size: 13, weight: .regular))
                                        .lineLimit(1)
                                    Image(systemName: "arrow.right")
                                        .font(.caption2.weight(.medium))
                                }
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 16)
                                .frame(minHeight: ElsepageSpacing.touchTarget)
                                .elsepageFloatingGlass(Capsule())
                            }
                            .buttonStyle(.plain)
                            // Clear the 64pt floating split tab bar drawn by
                            // AppShell's bottom safeAreaInset plus the visual
                            // top inset of its glass capsule; 78pt still kissed
                            // the bar on-device, 102pt was too tight, 118pt
                            // leaves a clear breathing gap above the tab bar.
                            .padding(.bottom, 14 + 64 + 40)
                        }
                        .opacity(Double(max(0, 1 - focusProgress)))
                        .allowsHitTesting(focusProgress < 0.05)
                    }
                }

                if let focused = focusedSelection {
                    let latestBook = model.booksByID[focused.book.id] ?? focused.book
                    FocusedBookOverlay(
                        book: latestBook,
                        input: focused.input,
                        returnAfterReading: returnAfterReading,
                        progress: model.progress(for: latestBook) ?? 0,
                        aspect: CGFloat(BookSpine3DAssets.bookDepthMeters / BookSpine3DAssets.ptToMeters)
                            / CGFloat(BookSpineMetrics.height(for: latestBook, appearance: model.appearance(for: latestBook.id))),
                        viewportSize: proxy.size,
                        safeInsets: proxy.safeAreaInsets,
                        namespace: shelfTransitionNamespace,
                        hasPendingReflection: nextActionModel.pendingReflection?.book.id == latestBook.id
                            || nextActionModel.hasPendingDraft(for: latestBook.id),
                        focusProgress: $focusProgress,
                        onOpenReader: {
                            guard !turning else { return }
                            if reduceMotion { readerSelection = latestBook; return }
                            let preferences = model.readerModel(for: latestBook).preferences
                            paperColor = ReaderPageBackground.color(for: preferences.theme, colorScheme: spreadScheme)
                            turning = true
                            focused.input.fraction = Float(model.progress(for: latestBook) ?? 0)
                            Task {
                                await animateBook(focused.input, closing: false)
                                guard focusedSelection?.input === focused.input else { turning = false; return }
                                var tx = Transaction()
                                tx.disablesAnimations = true
                                withTransaction(tx) { readerSelection = latestBook }
                            }
                        },
                        onPresentReflection: presentReflection,
                        onRequestCustomize: {
                            bookToCustomize = latestBook
                        },
                        onRequestMoveSheet: {
                            bookToMove = latestBook
                        },
                        onRequestDelete: {
                            model.pendingDeletion = latestBook
                        }
                    )
                    .environment(\.shelfTurning, turning)
                    .allowsHitTesting(!turning)
                    .id(ObjectIdentifier(focused.input))
                    .zIndex(10)
                }
            }
            .coordinateSpace(name: "shelfStage")
            .onAppear {
                lastViewportWidth = Double(proxy.size.width)
            }
            .onChange(of: proxy.size.width) { _, newWidth in
                lastViewportWidth = Double(newWidth)
            }
        }
    }

    // MARK: - Search Results (Locates Book Directly on the Bookcase)

    @ViewBuilder
    private func searchResults(_ model: LibraryModel) -> some View {
        let matches = model.visibleBooks
        Group {
            if matches.isEmpty {
                VStack(spacing: 10) {
                    Text("书房里暂未翻到与「\(model.searchQuery)」相关的痕迹。")
                        .font(ElsepageFont.studyEmptyWhisper)
                        .tracking(0.5)
                        .lineSpacing(8)
                        .foregroundStyle(ElsepageColor.textPrimary)
                        .multilineTextAlignment(.center)
                    Text("换一个词，或回书架慢慢翻找。")
                        .font(.footnote)
                        .foregroundStyle(ElsepageColor.textTertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .padding(.horizontal, 24)
                .padding(.top, 120)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(matches) { book in
                            searchResultRow(book)
                        }
                    }
                    .padding(.horizontal, ElsepageSpacing.page)
                    .padding(.top, 66)
                    .padding(.bottom, 28)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .studyPaperCanvas()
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
                        .font(ElsepageFont.studyBookTitle)
                        .tracking(0.2)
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
            .padding(.horizontal, ElsepageSpacing.lg)
            .padding(.vertical, 14)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(ElsepageColor.border)
                    .frame(height: ElsepageBorder.hairline)
            }
            .contentShape(Rectangle())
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
                bookToCustomize = book
            } label: {
                Label("自定义书脊外观", systemImage: "paintbrush")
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
        VStack(spacing: ElsepageSpacing.xl) {
            Image(systemName: "books.vertical")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(ElsepageColor.accent)
                .accessibilityHidden(true)
            VStack(spacing: ElsepageSpacing.sm) {
                Text("书架还空着，先请一本书进来。")
                    .font(ElsepageFont.studyEmptyWhisper)
                    .tracking(0.5)
                    .lineSpacing(8)
                    .foregroundStyle(ElsepageColor.textPrimary)
                    .multilineTextAlignment(.center)
                Text("支持导入本地 EPUB 电子书")
                    .font(.footnote)
                    .foregroundStyle(ElsepageColor.textTertiary)
            }
            Button("导入一本书") { importing = true }
                .buttonStyle(.borderedProminent)
                .tint(.elsepageInteractive)
                .foregroundStyle(Color.elsepageOnInteractive)
                .disabled(model.isImporting)
        }
        .padding(ElsepageSpacing.xxl)
    }

    private var importStatus: some View {
        HStack(spacing: ElsepageSpacing.sm) {
            ProgressView()
            Text("正在导入 EPUB…").font(.subheadline.weight(.medium))
        }
        .padding(.horizontal, ElsepageSpacing.lg)
        .padding(.vertical, ElsepageSpacing.sm)
        .background(Color.elsepageSurface, in: Capsule())
        .overlay(Capsule().stroke(Color.elsepageBorder))
        .padding(.bottom, ElsepageSpacing.sm)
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
                        .foregroundStyle(.primary)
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
                .opacity(Double(max(0, 1 - focusProgress * 1.4)) * (isDragging3DBook ? 0.25 : 1.0))
                .allowsHitTesting(focusedSelection == nil && !isDragging3DBook)

                Spacer(minLength: 0)

                // Exact same 44×44 top-right circular glass slot: smoothly cross-fades in place
                // between Settings (`gearshape`) and focused book actions (`ellipsis`) with 0pt offset.
                ZStack {
                    ElsepageFloatingGlassButton(systemName: "gearshape", accessibilityLabel: "设置") {
                        showsSettings = true
                    }
                    .opacity(Double(max(0, 1 - focusProgress * 1.6)) * (isDragging3DBook ? 0.25 : 1.0))
                    .scaleEffect(1 - 0.12 * min(1, focusProgress))
                    .allowsHitTesting(focusedSelection == nil && !isDragging3DBook)

                    if let focused = focusedSelection {
                        let latestBook = model.booksByID[focused.book.id] ?? focused.book
                        Menu {
                            Button {
                                bookToCustomize = latestBook
                            } label: {
                                Label("自定义书脊外观", systemImage: "paintbrush")
                            }
                            Button {
                                bookToMove = latestBook
                            } label: {
                                Label("移至其他书架层", systemImage: "books.vertical")
                            }
                            Divider()
                            Button(role: .destructive) {
                                model.pendingDeletion = latestBook
                            } label: {
                                Label("从书架移除", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(.primary)
                                .frame(width: 44, height: 44)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .elsepageFloatingGlass(Circle())
                        .accessibilityLabel("更多书籍选项")
                        .opacity(Double(max(0, (focusProgress - 0.25) / 0.75)))
                        .scaleEffect(0.88 + 0.12 * min(1, focusProgress))
                        .allowsHitTesting(focusProgress > 0.45)
                    }
                }
                .frame(width: 44, height: 44)
            }
        }
        .padding(.horizontal, ElsepageSpacing.page)
        .padding(.top, 6)
    }

    // MARK: - Pending Reflection

    private func presentReflection() {
        if let pendingDraft = nextActionModel.pendingDraft,
           let sessionID = pendingDraft.sessionID,
           let book = model.books.first(where: { $0.id == pendingDraft.bookID }) {
            let syntheticSession = ReadingSession(
                id: sessionID,
                bookID: book.id,
                startedAt: pendingDraft.updatedAt,
                endedAt: pendingDraft.updatedAt,
                startLocator: pendingDraft.primaryLocator,
                endLocator: pendingDraft.primaryLocator
            )
            let sessionModel = SessionReflectionModel(
                book: book,
                summary: SessionEndingSummary(session: syntheticSession),
                locator: pendingDraft.primaryLocator,
                additionalLocators: pendingDraft.visitedLocators,
                linkedHighlightIDs: pendingDraft.linkedHighlightIDs,
                highlightTexts: pendingDraft.highlightTexts,
                reflectionRepository: model.reflectionRepository,
                readerAgent: model.readerAgent,
                makePolishService: model.makePolishService,
                achievements: achievements,
                recordAgentDiscussion: { sessionID in
                    try? await model.sessionService.recordAgentDiscussion(id: sessionID)
                }
            )
            let audioStore = AudioFileStore.live()
            let urls = pendingDraft.audioDraftFileNames.compactMap { name -> URL? in
                guard let url = try? audioStore.draftURL(named: name),
                      FileManager.default.fileExists(atPath: url.path) else { return nil }
                return url
            }
            sessionModel.applyRestoredDraft(pendingDraft, draftAudioURLs: urls)
            didSaveReflectionInSheet = false
            presentedReflectionSessionID = pendingDraft.sessionID
            reflection = sessionModel
            return
        }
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
                            usableRowWidth: usableRowWidth,
                            appearances: model.spineAppearances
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
            .studyPaperCanvas()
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

/// Interactive per-book spine appearance studio: lets the reader customize
/// bundled LXGW WenKai / system typography, heritage spine colors, bookbinding
/// dress, and physical proportions with live 2D + 3D bookcase preview and one-tap
/// reset to the curated default configuration.
private struct BookSpineCustomizeSheet: View {
    @Environment(\.dismiss) private var dismiss

    let book: Book
    @Bindable var model: LibraryModel

    @State private var draft: BookSpineAppearance

    init(book: Book, model: LibraryModel) {
        self.book = book
        self.model = model
        _draft = State(initialValue: model.appearance(for: book.id))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    liveSpineStage
                    fontSelector
                    colorSelector
                    bindingSelector
                    shapeSelector
                }
                .padding(.horizontal, ElsepageSpacing.page)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .studyPaperCanvas()
            .navigationTitle("书脊外观")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("恢复默认") {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        apply(.default)
                    }
                    .disabled(draft.isDefault)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private var liveSpineStage: some View {
        let autoColor = model.automaticColorPreset(for: book)
        let preview = BookSpine3DAssets.previewSpineImage(
            for: book,
            appearance: draft,
            automaticColorPreset: autoColor,
            progress: model.progress(for: book) ?? 0
        )
        let widthPt = CGFloat(BookSpineMetrics.width(for: book, appearance: draft))
        let heightPt = CGFloat(BookSpineMetrics.height(for: book, appearance: draft))
        let previewScale: CGFloat = 1.06

        return VStack(spacing: 10) {
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.14, green: 0.08, blue: 0.06),
                                Color(red: 0.21, green: 0.12, blue: 0.09),
                                Color(red: 0.16, green: 0.09, blue: 0.06)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color.white.opacity(0.08), lineWidth: ElsepageBorder.hairline)
                    }

                // Subtle mahogany shelf plank lip at the bottom of the preview alcove
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.29, green: 0.16, blue: 0.11),
                                Color(red: 0.19, green: 0.10, blue: 0.07)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(height: 14)
                    .clipShape(
                        UnevenRoundedRectangle(
                            bottomLeadingRadius: 16,
                            bottomTrailingRadius: 16
                        )
                    )

                // Soft floor contact shadow directly beneath the book spine
                Ellipse()
                    .fill(Color.black.opacity(0.55))
                    .frame(width: widthPt * previewScale * 1.45, height: 10)
                    .blur(radius: 4)
                    .offset(y: -10)

                Image(uiImage: preview)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: widthPt * previewScale, height: heightPt * previewScale)
                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                    .shadow(color: Color.black.opacity(0.42), radius: 10, x: 4, y: 4)
                    .padding(.bottom, 14)
                    .animation(.spring(response: 0.30, dampingFraction: 0.85), value: draft)
            }
            .frame(height: 242)

            Text(book.title)
                .font(.footnote)
                .foregroundStyle(ElsepageColor.textSecondary)
                .lineLimit(1)
        }
    }

    private var fontSelector: some View {
        selectorSection(title: "书脊字体") {
            ForEach(BookSpineFontPreset.allCases) { preset in
                let isSelected = draft.font == preset
                let sampleFont = Font(BookSpine3DAssets.resolvedUIFont(preset: preset, size: 15, isCJK: true))
                Button {
                    var next = draft
                    next.font = preset
                    apply(next)
                } label: {
                    Text(preset.displayName)
                        .font(preset == .automatic ? .subheadline : sampleFont)
                        .foregroundStyle(isSelected ? ElsepageColor.onAccent : ElsepageColor.textPrimary)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 38)
                        .background(
                            isSelected ? ElsepageColor.accent : ElsepageColor.surface,
                            in: Capsule()
                        )
                        .overlay {
                            Capsule()
                                .stroke(
                                    isSelected ? Color.clear : ElsepageColor.border.opacity(0.8),
                                    lineWidth: ElsepageBorder.hairline
                                )
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private var colorSelector: some View {
        let autoPreset = model.automaticColorPreset(for: book)
        let isCoverDerived = model.hasCoverDerivedColor(for: book)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("书脊色调")
                    .font(.footnote)
                    .foregroundStyle(ElsepageColor.textSecondary)
                Spacer(minLength: 8)
                if draft.color == .automatic {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color(uiColor: BookSpine3DAssets.swatchColor(for: autoPreset)))
                            .frame(width: 10, height: 10)
                            .overlay {
                                Circle().stroke(Color.black.opacity(0.18), lineWidth: 0.5)
                            }
                        Text("\(isCoverDerived ? "随封面" : "自动")：\(autoPreset.displayName)")
                            .font(.caption)
                            .foregroundStyle(ElsepageColor.textTertiary)
                    }
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 9) {
                    ForEach(BookSpineColorPreset.allCases) { preset in
                        let isSelected = draft.color == preset
                        Button {
                            var next = draft
                            next.color = preset
                            apply(next)
                        } label: {
                            HStack(spacing: 7) {
                                if preset == .automatic {
                                    Circle()
                                        .fill(Color(uiColor: BookSpine3DAssets.swatchColor(for: autoPreset)))
                                        .frame(width: 14, height: 14)
                                        .overlay {
                                            Circle()
                                                .stroke(
                                                    isSelected ? Color.white.opacity(0.45) : Color.black.opacity(0.18),
                                                    lineWidth: 0.5
                                                )
                                        }
                                } else {
                                    Circle()
                                        .fill(Color(uiColor: BookSpine3DAssets.swatchColor(for: preset)))
                                        .frame(width: 14, height: 14)
                                        .overlay {
                                            Circle()
                                                .stroke(
                                                    isSelected ? Color.white.opacity(0.45) : Color.black.opacity(0.18),
                                                    lineWidth: 0.5
                                                )
                                        }
                                }
                                Text(preset.displayName)
                                    .font(.subheadline)
                                    .foregroundStyle(isSelected ? ElsepageColor.onAccent : ElsepageColor.textPrimary)
                            }
                            .padding(.horizontal, 13)
                            .frame(minHeight: 38)
                            .background(
                                isSelected ? ElsepageColor.accent : ElsepageColor.surface,
                                in: Capsule()
                            )
                            .overlay {
                                Capsule()
                                    .stroke(
                                        isSelected ? Color.clear : ElsepageColor.border.opacity(0.8),
                                        lineWidth: ElsepageBorder.hairline
                                    )
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.vertical, 1)
            }
        }
    }

    private var bindingSelector: some View {
        selectorSection(title: "装帧样貌") {
            ForEach(BookSpineBindingStyle.allCases) { preset in
                pillChip(title: preset.displayName, isSelected: draft.binding == preset) {
                    var next = draft
                    next.binding = preset
                    apply(next)
                }
            }
        }
    }

    private var shapeSelector: some View {
        selectorSection(title: "书本形态") {
            ForEach(BookSpineShapePreset.allCases) { preset in
                pillChip(title: preset.displayName, isSelected: draft.shape == preset) {
                    var next = draft
                    next.shape = preset
                    apply(next)
                }
            }
        }
    }

    private func selectorSection<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(ElsepageColor.textSecondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 9) {
                    content()
                }
                .padding(.vertical, 1)
            }
        }
    }

    private func pillChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(isSelected ? ElsepageColor.onAccent : ElsepageColor.textPrimary)
                .padding(.horizontal, 14)
                .frame(minHeight: 38)
                .background(
                    isSelected ? ElsepageColor.accent : ElsepageColor.surface,
                    in: Capsule()
                )
                .overlay {
                    Capsule()
                        .stroke(
                            isSelected ? Color.clear : ElsepageColor.border.opacity(0.8),
                            lineWidth: ElsepageBorder.hairline
                        )
                }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func apply(_ next: BookSpineAppearance) {
        UISelectionFeedbackGenerator().selectionChanged()
        draft = next
        model.setAppearance(next, for: book.id)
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
