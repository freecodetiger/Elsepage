import Foundation
import ReaderCore
import ReflectionCore
import SwiftUI
import UIKit

struct ReaderScreen: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State var model: ReaderModel
    @State private var presentedSheet: ReaderSheet?
    @State private var reflectionPrompt: SessionReflectionModel?
    @State private var dismissAfterReflection = false
    @State private var showsSettings = false
    @State private var inkVisible = false
    var closeSpread: (() -> Void)? = nil
    let onPaperChange: ((Color) -> Void)?
    let fromSpread: Bool
    @State private var closingBook = false
    let openingCover: UIImage?
    let settings: SettingsRootModel?
    let onOpenSettings: (() -> Void)?
    let onReflectionSaved: () -> Void

    init(
        model: ReaderModel,
        achievements: AchievementModel? = nil,
        openingCover: UIImage? = nil,
        fromSpread: Bool = false,
        closeSpread: (() -> Void)? = nil,
        onPaperChange: ((Color) -> Void)? = nil,
        settings: SettingsRootModel? = nil,
        onOpenSettings: (() -> Void)? = nil,
        onReflectionSaved: @escaping () -> Void = {}
    ) {
        _model = State(initialValue: model)
        model.achievements = achievements
        self.fromSpread = fromSpread
        self.closeSpread = closeSpread
        self.onPaperChange = onPaperChange
        self.openingCover = openingCover
        self.settings = settings
        self.onOpenSettings = onOpenSettings
        self.onReflectionSaved = onReflectionSaved
    }

    var body: some View {
        ZStack {
            themeBackground.ignoresSafeArea()

            if model.isPrepared {
                ReadiumReaderView(
                    model: model,
                    preferences: model.preferences,
                    highlights: model.highlights,
                    notes: model.notes,
                    jumpTargetJSON: model.jumpTargetJSON,
                    colorScheme: colorScheme
                )
                .ignoresSafeArea()
                .transition(reduceMotion ? .identity : .opacity)
            } else {
                Group { if fromSpread { themeBackground.ignoresSafeArea() } else { readerOpeningPlaceholder } }
                    .transition(reduceMotion ? .identity : .opacity)
            }

            // Covers the window before the first chapter paints. Readium only
            // injects its `viewport` meta on load, so until then the web view
            // lays out in WebKit's 980pt default viewport: wider than the
            // screen, cropped on the right, and freely draggable in scroll
            // mode. Showing the cover one beat longer hides all of it.
            if model.isPrepared, !model.hasRenderedFirstPage {
                Group { if fromSpread { themeBackground.ignoresSafeArea() } else { readerOpeningPlaceholder } }
                    .background(themeBackground.ignoresSafeArea())
                    .transition(reduceMotion ? .identity : .opacity)
            }

            if model.isPrepared, model.showsControls, model.reflectionMode != .listening {
                readerChrome
                    .environment(\.colorScheme, readerColorScheme)
                    .transition(.opacity)
            }

            if model.isPrepared {
                ReaderAnnotationOverlays(
                    model: model,
                    noticeBottomInset: annotationNoticeBottomInset
                )
                // Menus and notices float over the page, so they must follow the
                // reading theme rather than the system. With a dark page in a
                // light system the chrome text used to resolve to near-black.
                .environment(\.colorScheme, readerColorScheme)
            }

            if model.isPrepared, model.reflectionMode == .listening {
                ReaderAmbientVoiceOverlay(
                    themeBackground: themeBackground,
                    progress: model.progress,
                    audioLevel: model.liveAudioLevel,
                    echoText: model.reflectionEchoText,
                    onCancel: { model.cancelAmbientVoiceTake() },
                    onConfirm: { model.confirmVoiceTake() },
                    onSwitchToKeyboard: { model.openKeyboardInReflection() }
                )
                .environment(\.colorScheme, readerColorScheme)
                .transition(.opacity)
            }

            if model.isPrepared,
               model.reflectionMode == .drawer,
               let reflection = model.reflectionSession {
                ReaderReflectionDrawerOverlay(
                    readerModel: model,
                    reflection: reflection,
                    themeBackground: themeBackground,
                    onSaved: { _ in onReflectionSaved() },
                    onRevealSource: { evidence in jumpToCitation(evidence) },
                    onRevealLocator: { locator in model.revealSource(locator: locator) }
                )
                .environment(\.colorScheme, readerColorScheme)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .overlay {
            if fromSpread {
                themeBackground.ignoresSafeArea()
                    .opacity(inkVisible && !closingBook ? 0 : 1)
                    .allowsHitTesting(false)
                    .task(id: model.hasRenderedFirstPage) {
                        guard model.hasRenderedFirstPage else { return }
                        try? await Task.sleep(for: .milliseconds(65))
                        guard !Task.isCancelled else { return }
                        withAnimation(.easeInOut(duration: 0.48)) { inkVisible = true }
                    }
            }
        }
        .onChange(of: themeBackground, initial: true) { _, color in onPaperChange?(color) }
        .animation(ElsepageMotion.interactive(reduceMotion: reduceMotion), value: model.showsControls)
        .animation(ElsepageMotion.interactive(reduceMotion: reduceMotion), value: model.reflectionMode)
        .animation(ElsepageMotion.moment(reduceMotion), value: model.isPrepared)
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .interactiveDismissDisabled(true)
        .statusBarHidden(model.isPrepared && (!model.showsControls || model.reflectionMode == .listening))
        .task {
            model.perfOpenBeganAt = CFAbsoluteTimeGetCurrent()
            model.perfOpenInterval = Perf.shared.begin(.readerOpen)
            await model.prepare()
        }
        .sheet(item: $presentedSheet) { sheet in
            readerSheetChrome(
                Group {
                    switch sheet {
                    case .contents: ContentsSheet(model: model)
                    case .search: ReaderSearchSheet(model: model)
                    case .annotations:
                        ReaderAnnotationsSheet(
                            model: model,
                            onSelectAnnotation: { annotation in
                                if let highlight = annotation.highlight {
                                    // Menu opens in place once the jump arrives.
                                    model.jumpToHighlight(highlight.id)
                                    presentedSheet = nil
                                } else if let note = annotation.note {
                                    model.jump(to: note.locator)
                                    presentedSheet = nil
                                    model.openNoteEditor(.note(note.id))
                                }
                            },
                            onSelectThought: { item in
                                presentedSheet = nil
                                model.openSavedThought(item)
                            }
                        )
                    case .appearance: ReaderAppearanceSheet(model: model)
                    }
                }
            )
        }
        .sheet(item: $model.noteEditorRequest, onDismiss: {
            // Reset explicitly so a later request with the same note always
            // re-presents, whatever the automatic dismissal path did.
            model.noteEditorRequest = nil
        }) { request in
            readerSheetChrome(NoteEditorSheet(model: model, target: request.target))
        }
        .sheet(item: $model.helpPresentation) { presentation in
            readerSheetChrome(
                ReaderHelpSheet(
                    model: presentation.model,
                    openCitation: { evidence in jumpToCitation(evidence) },
                    onOpenSettings: openSettingsAction
                )
            )
        }
        .sheet(isPresented: $showsSettings) {
            if let settings {
                SettingsView(model: settings)
                    .environment(\.colorScheme, readerColorScheme)
            }
        }
        .sheet(item: $model.contextReflection) { reflection in
            readerSheetChrome(
                SessionReflectionSheet(model: reflection, onSaved: { _ in }) { evidence in
                    jumpToCitation(evidence)
                }
            )
        }
        .sheet(item: $reflectionPrompt, onDismiss: {
            if dismissAfterReflection { closeReader() }
        }) { reflection in
            readerSheetChrome(
                SessionReflectionSheet(model: reflection, onSaved: { _ in onReflectionSaved() }) { evidence in
                    jumpToCitation(evidence)
                }
            )
        }
        .alert("无法完成操作", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("好") {}
        } message: {
            Text(model.errorMessage ?? "")
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await model.resumeReadingSession() }
                return
            }
            // Annotation menu anchors are screen coordinates; drop them while
            // backgrounded so they cannot reappear stale after relaunch.
            model.clearTransientAnnotationUI(reason: "background")
            model.persistPendingReflectionDraftIfNeeded()
            model.savePreferences()
            Task {
                await model.flushPosition()
                await model.flushPreferences()
                // Reading time is foreground time: a book parked in a pocket
                // overnight is minutes, not hundreds of them.
                await model.pauseReadingSession()
            }
        }
        .onAppear {
            // Coming back to a book that was left open — no backgrounding in
            // between — needs the clock restarted explicitly: the session was
            // paused when the reader disappeared.
            Task { await model.resumeReadingSession() }
        }
        .onDisappear {
            model.persistPendingReflectionDraftIfNeeded()
            model.savePreferences()
            Task {
                await model.flushPosition()
                await model.flushPreferences()
                await model.pauseReadingSession()
            }
        }
    }

    /// Keeps the zoom destination visually related to the book after the
    /// transition finishes. The EPUB remains free to prepare asynchronously;
    /// only this placeholder is replaced once the reader is ready.
    private var readerOpeningPlaceholder: some View {
        VStack(spacing: ElsepageSpacing.xl) {
            ElsepageBookCover(
                image: openingCover,
                title: model.book.title,
                author: model.book.author,
                seed: ElsepageBookCoverMetrics.seed(for: model.book.id.rawValue),
                width: 168
            )

            ProgressView()
                .controlSize(.small)
                .tint(.elsepageInteractive)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("正在打开《\(model.book.title)》")
    }

    private var readerChrome: some View {
        VStack(spacing: 0) {
            topChrome

            Spacer(minLength: 0)

            // A11Y-01: at accessibility Dynamic Type sizes a single row cannot
            // fit on narrow widths, so the bar wraps into two stacked rows.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: ElsepageSpacing.md) {
                    bottomBarButtons
                    bottomBarProgress
                }
                VStack(alignment: .leading, spacing: ElsepageSpacing.xs) {
                    HStack(spacing: ElsepageSpacing.md) {
                        bottomBarButtons
                    }
                    bottomBarProgress
                }
            }
            .padding(.horizontal, ElsepageSpacing.sm)
            .frame(minHeight: ReaderChromeMetrics.bottomBarHeight)
            .elsepageFloatingGlass(Capsule())
            // Same inset as the root screens: a 12pt capsule next to a 16pt
            // page edge reads as misalignment, not as a floating layer.
            .padding(.horizontal, ElsepageSpacing.page)
        }
        .foregroundStyle(ElsepageColor.textPrimary)
        // A short page-colour fade, not a reserved band: the capsule still
        // floats over the text, but a line ending at the capsule edge fades
        // out instead of being sliced in half. Only present with the chrome.
        .background(alignment: .top) { chromeScrim(edge: .top) }
        .background(alignment: .bottom) { chromeScrim(edge: .bottom) }
        // Capping chrome text growth keeps the floating capsules predictable at
        // accessibility sizes. Reading text itself follows the reader's font
        // size, not Dynamic Type.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func chromeScrim(edge: VerticalEdge) -> some View {
        LinearGradient(
            stops: edge == .top
                ? [
                    .init(color: themeBackground, location: 0),
                    .init(color: themeBackground, location: 0.88),
                    .init(color: themeBackground.opacity(0), location: 1),
                ]
                : [
                    .init(color: themeBackground.opacity(0), location: 0),
                    .init(color: themeBackground, location: 0.12),
                    .init(color: themeBackground, location: 1),
                ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: ReaderChromeMetrics.scrimHeight)
        .allowsHitTesting(false)
    }

    /// One floating capsule, like the bottom bar. It deliberately sits over the
    /// page instead of reserving a band above it: the text keeps the full page,
    /// and the transient chrome is the only thing that covers it.
    private var topChrome: some View {
        HStack(spacing: ElsepageSpacing.xs) {
            chromeIcon("xmark", label: "结束阅读并返回书架") { finishReading() }
            if model.canNavigateBack {
                chromeIcon("arrow.uturn.backward", label: "返回跳转前位置") { model.navigateBack() }
            }

            VStack(alignment: .leading, spacing: 0) {
                Text(model.book.title)
                    .font(ElsepageFont.studyBookTitle)
                    .tracking(0.2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if let chapter = model.currentChapterTitle {
                    Text(chapter)
                        .font(ElsepageFont.caption2)
                        .foregroundStyle(ElsepageColor.textSecondary)
                        .lineLimit(1)
                }
            }
            // A11Y-02: title + current chapter read as one element.
            .accessibilityElement(children: .combine)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, ElsepageSpacing.xs)

            chromeIcon("magnifyingglass", label: "搜索正文") { presentedSheet = .search }
            chromeIcon("textformat.size", label: "阅读设置") { presentedSheet = .appearance }
        }
        .padding(.horizontal, ElsepageSpacing.sm)
        .frame(height: ReaderChromeMetrics.topBarHeight)
        .elsepageFloatingGlass(Capsule())
        .padding(.horizontal, ElsepageSpacing.page)
        .padding(.top, ElsepageSpacing.xs)
    }

    private func chromeIcon(_ systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .medium))
                .frame(width: ElsepageSpacing.touchTarget, height: ElsepageSpacing.touchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var bottomBarButtons: some View {
        HStack(spacing: ElsepageSpacing.xs) {
            barButton("目录", systemName: "list.bullet.indent") { presentedSheet = .contents }
            barButton("痕迹", systemName: "text.alignleft") { presentedSheet = .annotations }
            barButton("说说", systemName: "waveform") {
                Task { await model.startAmbientReflection() }
            }
        }
    }

    private var annotationNoticeBottomInset: CGFloat {
        if model.helpPresentation != nil { return 184 }
        if model.reflectionMode == .listening { return 116 }
        if model.reflectionMode == .drawer, model.reflectionDrawerDetent == .collapsed { return 96 }
        return 0
    }

    /// Icon + short label. The label is what makes these discoverable at a
    /// glance; the 44pt row keeps the touch target while staying compact.
    private func barButton(_ title: String, systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: systemName)
                    .font(.system(size: 17, weight: .regular))
                Text(title)
                    .font(ElsepageFont.caption2)
                    .foregroundStyle(ElsepageColor.textSecondary)
            }
            .frame(minWidth: 48, minHeight: ElsepageSpacing.touchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private var bottomBarProgress: some View {
        HStack(spacing: ElsepageSpacing.sm) {
            // The bar is decorative: a 4pt-tall control exposes a hit area far
            // below 44pt, so the percentage text carries the accessibility
            // value instead of duplicating it.
            ProgressView(value: model.progress)
                .tint(ElsepageColor.accent)
                .accessibilityHidden(true)
            Text(model.progress, format: .percent.precision(.fractionLength(0)))
                .font(ElsepageFont.caption2.monospacedDigit())
                .foregroundStyle(ElsepageColor.textSecondary)
                .frame(minWidth: 34, alignment: .trailing)
                .accessibilityLabel("阅读进度")
                .accessibilityValue(Text(model.progress, format: .percent.precision(.fractionLength(0))))
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
    }

    private var openSettingsAction: (() -> Void)? {
        if settings != nil {
            return { showsSettings = true }
        }
        return onOpenSettings
    }

    private func closeReader() {
        guard fromSpread else { dismiss(); return }
        withAnimation(.easeOut(duration: 0.16)) { closingBook = true } completion: {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) { if let closeSpread { closeSpread() } else { dismiss() } }
        }
    }

    private func finishReading() {
        // v0.5 (PRD F4 / §21.16): exiting the reader is never intercepted.
        // Any unfinished reflection draft is saved silently, progress flushes,
        // and the session closes cleanly before returning to the bookshelf.
        model.prepareReflectionForExit()
        Task {
            _ = await model.endReadingSession()
            closeReader()
        }
    }

    /// 从 Agent Citation 跳回原文 (PRD §10.3 / v0.5 F5.2): performs the jump
    /// and collapses the reflection drawer so the arrival is immediately visible
    /// without ever animating the EPUB content itself (P1).
    private func jumpToCitation(_ evidence: AgentResponseEvidence) {
        guard let locator = evidence.locator else { return }
        model.revealSource(locator: locator)
    }

    /// The page's own colour, taken from the same mapping Readium renders with.
    /// The chrome floats over the page, so any other value shows up as a grey
    /// band around the capsules: `elsepageBackground` is the app canvas, which
    /// in light mode is not the white the reader draws.
    private var themeBackground: Color {
        ReaderPageBackground.color(for: model.preferences.theme, colorScheme: colorScheme)
    }

    /// The reading theme owns the page, so it also owns every overlay drawn on
    /// top of it. A dark page in a light system used to give the floating chrome
    /// dark text on a black capsule.
    private var readerColorScheme: ColorScheme {
        switch model.preferences.theme {
        case .system: colorScheme
        case .light, .sepia: .light
        case .dark: .dark
        }
    }

    /// Sheets are a new environment root, so the reader theme has to be pushed
    /// in explicitly. Without this a dark page opened a light sheet (and vice
    /// versa), and the default material let body text show through the form.
    private func readerSheetChrome<Content: View>(_ content: Content) -> some View {
        content
            .environment(\.colorScheme, readerColorScheme)
            .presentationBackground(
                ReaderPageBackground.color(for: model.preferences.theme, colorScheme: colorScheme)
            )
    }
}

/// Shared geometry for the reader chrome.
/// The chrome floats over the page and reserves no content inset: the EPUB uses
/// the full safe area, so showing or hiding the transient capsule never
/// reflows the text and never leaves a permanent blank band.
enum ReaderChromeMetrics {
    static let topBarHeight: CGFloat = 48
    static let bottomBarHeight: CGFloat = 48
    /// Extra space kept free above the content, excluding the window's safe
    /// area. Zero: the capsule is an overlay, not a layout row.
    static let contentTopInset: CGFloat = 0
    /// Extra space kept free below the content, excluding the window's safe
    /// area. Zero: same reason as the top.
    static let contentBottomInset: CGFloat = 0
    /// Height of the page-colour fade under the floating chrome. It softens
    /// the line at the capsule edge without reserving layout space.
    static let scrimHeight: CGFloat = 72
}

private enum ReaderSheet: Identifiable {
    case contents, search, annotations, appearance

    var id: String {
        switch self {
        case .contents: "contents"
        case .search: "search"
        case .annotations: "annotations"
        case .appearance: "appearance"
        }
    }
}

private struct ContentsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: ReaderModel

    var body: some View {
        NavigationStack {
            Group {
                if model.chapters.isEmpty {
                    VStack(spacing: 10) {
                        Text("这本书没有留下目录。")
                            .font(ElsepageFont.studyEmptyWhisper)
                            .tracking(0.5)
                            .lineSpacing(8)
                            .foregroundStyle(ElsepageColor.textPrimary)
                            .multilineTextAlignment(.center)
                        Text("仍可顺着正文慢慢读下去。")
                            .font(.footnote)
                            .foregroundStyle(ElsepageColor.textTertiary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, 24)
                } else {
                    ScrollViewReader { proxy in
                        List(model.chapters) { chapter in
                            Button {
                                model.jump(to: chapter)
                                dismiss()
                            } label: {
                                HStack(spacing: ElsepageSpacing.sm) {
                                    Text(chapter.title)
                                        .lineLimit(2)
                                    Spacer(minLength: 0)
                                    if chapter.id == model.currentChapterID {
                                        Image(systemName: "checkmark")
                                            .font(.caption.weight(.semibold))
                                    }
                                }
                                .foregroundStyle(chapter.id == model.currentChapterID ? ElsepageColor.accent : ElsepageColor.textPrimary)
                                .padding(.leading, CGFloat(chapter.depth) * ElsepageSpacing.lg)
                                .frame(minHeight: ElsepageSpacing.controlHeight)
                            }
                            .id(chapter.id)
                            .listRowBackground(ElsepageColor.surface)
                            .accessibilityHint("跳转到这一章")
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                        .onAppear {
                            // Open the table of contents at the chapter being
                            // read, not at the book's first page.
                            guard let current = model.currentChapterID else { return }
                            proxy.scrollTo(current, anchor: .center)
                        }
                    }
                }
            }
            .studyPaperCanvas()
            .navigationTitle("目录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct ReaderSearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: ReaderModel
    @State private var query = ""

    var body: some View {
        NavigationStack {
            Group {
                if model.isSearching { ProgressView("正在搜索…") }
                else if model.searchResults.isEmpty {
                    let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    VStack(spacing: 10) {
                        Text(trimmedQuery.isEmpty ? "翻找这本书里的句子。" : "书房里暂未翻到与「\(trimmedQuery)」相关的痕迹。")
                            .font(ElsepageFont.studyEmptyWhisper)
                            .tracking(0.5)
                            .lineSpacing(8)
                            .foregroundStyle(ElsepageColor.textPrimary)
                            .multilineTextAlignment(.center)
                        Text(trimmedQuery.isEmpty ? "输入关键词，查找书中内容。" : "换一个词，或回书架慢慢翻找。")
                            .font(.footnote)
                            .foregroundStyle(ElsepageColor.textTertiary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, 24)
                } else {
                    List(model.searchResults) { result in
                        Button {
                            model.jump(to: result.locator); dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(result.excerpt)
                                    .font(ElsepageFont.studyQuote)
                                    .lineSpacing(7)
                                    .foregroundStyle(ElsepageColor.textPrimary)
                                    .lineLimit(3)
                                if let context = result.locator.textBefore {
                                    Text(context)
                                        .font(ElsepageFont.studyMeta)
                                        .foregroundStyle(ElsepageColor.textSecondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        .listRowBackground(ElsepageColor.surface)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .studyPaperCanvas()
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "搜索本书")
            .task(id: query) {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                await model.search(query)
            }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct ReaderAnnotationsSheet: View {
    private enum Entry: Identifiable {
        case thought(ReaderBookThoughtItem)
        case annotation(ReaderAnnotation)

        var id: String {
            switch self {
            case .thought(let item): "thought-\(item.id.description)"
            case .annotation(let annotation): "ann-\(annotation.id.uuidString)"
            }
        }

        var locator: BookLocator? {
            switch self {
            case .thought(let item): item.primaryLocator
            case .annotation(let annotation): annotation.locator
            }
        }

        var date: Date {
            switch self {
            case .thought(let item): item.reflection.createdAt
            case .annotation(let annotation): annotation.highlight?.createdAt ?? annotation.note!.createdAt
            }
        }
    }

    @Environment(\.dismiss) private var dismiss
    @Bindable var model: ReaderModel
    let onSelectAnnotation: (ReaderAnnotation) -> Void
    let onSelectThought: (ReaderBookThoughtItem) -> Void

    private var entries: [Entry] {
        let highlighted = model.highlights.map { highlight in
            ReaderAnnotation(highlight: highlight, note: model.notes.first { $0.highlightID == highlight.id })
        }
        let independentNotes = model.notes
            .filter { $0.highlightID == nil }
            .map { ReaderAnnotation(highlight: nil, note: $0) }
        let annotationEntries = (highlighted + independentNotes).map(Entry.annotation)
        let thoughtEntries = model.bookThoughts.map(Entry.thought)
        return (thoughtEntries + annotationEntries)
            .sorted { lhs, rhs in
                if let leftLoc = lhs.locator, let rightLoc = rhs.locator,
                   let left = model.annotationSortKey(for: leftLoc),
                   let right = model.annotationSortKey(for: rightLoc),
                   left != right {
                    return left < right
                }
                return lhs.date < rhs.date
            }
    }

    var body: some View {
        NavigationStack {
            Group {
                if entries.isEmpty {
                    VStack(spacing: ElsepageSpacing.sm) {
                        Text("尚无阅读痕迹。")
                            .font(ElsepageFont.studyEmptyWhisper)
                            .tracking(0.5)
                            .lineSpacing(8)
                            .foregroundStyle(ElsepageColor.textPrimary)
                        Text("选中文字划线，或点「说说」记录想法")
                            .font(.footnote)
                            .foregroundStyle(ElsepageColor.textTertiary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(entries) { entry in
                                Button {
                                    switch entry {
                                    case .thought(let item): onSelectThought(item)
                                    case .annotation(let annotation): onSelectAnnotation(annotation)
                                    }
                                } label: {
                                    rowContent(for: entry)
                                }
                                .buttonStyle(.plain)

                                Rectangle()
                                    .fill(ElsepageColor.border)
                                    .frame(height: ElsepageBorder.hairline)
                                    .padding(.leading, ElsepageSpacing.page)
                            }
                        }
                    }
                }
            }
            .studyPaperCanvas()
            .navigationTitle("痕迹")
            .navigationBarTitleDisplayMode(.inline)
            .task { await model.loadBookThoughts() }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private func rowContent(for entry: Entry) -> some View {
        switch entry {
        case .thought(let item):
            VStack(alignment: .leading, spacing: ElsepageSpacing.sm) {
                Text(item.reflection.displayText)
                    .font(ElsepageFont.studyUserReflection)
                    .lineSpacing(7)
                    .foregroundStyle(ElsepageColor.textPrimary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(3)
                Text(thoughtMeta(for: item))
                    .font(ElsepageFont.studyMeta)
                    .foregroundStyle(ElsepageColor.textTertiary)
            }
            .padding(.leading, ElsepageSpacing.md)
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(ElsepageColor.accent)
                    .frame(width: 2)
                    .padding(.vertical, 2)
            }
            .padding(.horizontal, ElsepageSpacing.page)
            .padding(.vertical, ElsepageSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        case .annotation(let annotation):
            VStack(alignment: .leading, spacing: ElsepageSpacing.sm) {
                if let excerpt = annotation.locator.textHighlight, !excerpt.isEmpty {
                    Text(excerpt)
                        .font(ElsepageFont.studyQuote)
                        .lineSpacing(7)
                        .foregroundStyle(ElsepageColor.textPrimary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(3)
                }
                if let note = annotation.note {
                    Text(note.body)
                        .font(ElsepageFont.studyAssistantBody)
                        .lineSpacing(7)
                        .foregroundStyle(ElsepageColor.textSecondary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                }
                Text(annotationMeta(for: annotation))
                    .font(ElsepageFont.studyMeta)
                    .foregroundStyle(ElsepageColor.textTertiary)
            }
            .padding(.leading, ElsepageSpacing.md)
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(annotation.highlight != nil ? ElsepageColor.accent.opacity(0.45) : ElsepageColor.textTertiary.opacity(0.6))
                    .frame(width: 2)
                    .padding(.vertical, 2)
            }
            .padding(.horizontal, ElsepageSpacing.page)
            .padding(.vertical, ElsepageSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
    }

    private func thoughtMeta(for item: ReaderBookThoughtItem) -> String {
        var parts = ["想法"]
        if let primary = item.primaryLocator {
            parts.append(model.annotationLocationLabel(for: primary))
        }
        if !item.visitedLocators.isEmpty {
            parts.append("回看 \(item.visitedLocators.count) 处")
        }
        return parts.joined(separator: " · ")
    }

    private func annotationMeta(for annotation: ReaderAnnotation) -> String {
        let kind = annotation.highlight != nil ? "高亮" : "旧笔记"
        return "\(kind) · \(model.annotationLocationLabel(for: annotation.locator))"
    }
}

private struct ReaderAnnotation: Identifiable {
    let highlight: Highlight?
    let note: Note?
    var id: UUID { highlight?.id ?? note!.id }
    var locator: BookLocator { highlight?.locator ?? note!.locator }
}

private struct AnnotationSortKey: Comparable {
    let chapterIndex: Int
    let progression: Double

    static func < (lhs: Self, rhs: Self) -> Bool {
        if lhs.chapterIndex != rhs.chapterIndex { return lhs.chapterIndex < rhs.chapterIndex }
        return lhs.progression < rhs.progression
    }
}

private extension ReaderModel {
    func annotationSortKey(for locator: BookLocator) -> AnnotationSortKey? {
        let resource = locator.href.split(separator: "#", maxSplits: 1).first.map(String.init) ?? locator.href
        guard let chapterIndex = chapters.firstIndex(where: { chapter in
            let chapterResource = chapter.href.split(separator: "#", maxSplits: 1).first.map(String.init) ?? chapter.href
            return chapterResource == resource
        }) else { return nil }
        return AnnotationSortKey(chapterIndex: chapterIndex, progression: locator.progression ?? 0)
    }

    func annotationLocationLabel(for locator: BookLocator) -> String {
        let chapter = chapters.first { chapter in
            let chapterResource = chapter.href.split(separator: "#", maxSplits: 1).first.map(String.init) ?? chapter.href
            let resource = locator.href.split(separator: "#", maxSplits: 1).first.map(String.init) ?? locator.href
            return chapterResource == resource
        }?.title
        let progress = locator.totalProgression ?? locator.progression
        if let chapter, let progress {
            return "\(chapter) · \(Int((progress * 100).rounded()))%"
        }
        return chapter ?? "原文位置"
    }
}

private struct ReaderAppearanceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: ReaderModel

    var body: some View {
        NavigationStack {
            Form {
                Section("主题") {
                    HStack(spacing: 12) {
                        themeButton(.system, "自动", .gray)
                        themeButton(.light, "明亮", .white)
                        themeButton(.sepia, "柔和", .elsepageReaderSepia)
                        themeButton(.dark, "深色", ElsepageColor.readerNight)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .contain)
                }
                .listRowBackground(ElsepageColor.surface)
                Section("排版") {
                    settingSlider("字号", value: $model.preferences.fontSize, range: 0.8 ... 1.6)
                    settingSlider("行高", value: $model.preferences.lineHeight, range: 0.8 ... 2.0)
                    settingSlider("页边距", value: $model.preferences.pageMargins, range: 0.5 ... 2.0)
                }
                .listRowBackground(ElsepageColor.surface)
                Section("阅读方式") {
                    Picker("阅读方式", selection: $model.preferences.readingMode) {
                        Text("分页").tag(ReadingMode.paginated)
                        Text("滚动").tag(ReadingMode.scroll)
                    }
                    .pickerStyle(.segmented)
                    Text("章节内上下滚动，章节之间左右滑动。")
                        .font(.footnote)
                        .foregroundStyle(ElsepageColor.textSecondary)
                }
                .listRowBackground(ElsepageColor.surface)
            }
            .scrollContentBackground(.hidden)
            .studyPaperCanvas()
            .tint(.elsepageInteractive)
            .navigationTitle("阅读设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("恢复默认") {
                        model.preferences = .default
                        model.savePreferences()
                    }
                    .font(.subheadline)
                }
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .onDisappear { model.savePreferences() }
    }

    private func themeButton(_ theme: ReaderTheme, _ title: String, _ color: Color) -> some View {
        Button { model.preferences.theme = theme } label: {
            VStack(spacing: 6) {
                Circle()
                    .fill(color)
                    .frame(width: 38, height: 38)
                    .overlay(
                        Circle().stroke(
                            model.preferences.theme == theme ? ElsepageColor.accent : ElsepageColor.border,
                            lineWidth: model.preferences.theme == theme ? 1.5 : 0.5
                        )
                    )
                    .overlay {
                        if model.preferences.theme == theme {
                            Image(systemName: "checkmark")
                                .font(.caption.bold())
                                .foregroundStyle(theme == .dark ? .white : .black)
                        }
                    }
                Text(title).font(.caption2).foregroundStyle(ElsepageColor.textPrimary)
            }
            .frame(maxWidth: .infinity)
            // A11Y-03: the whole cell (≥44pt tall) is the tap target.
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title)主题")
        .accessibilityAddTraits(model.preferences.theme == theme ? .isSelected : [])
    }

    private func settingSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack {
            Text(title)
                // A11Y-01: a fixed 52pt column clips at accessibility sizes; a
                // minimum lets the label wrap instead. The slider carries the
                // label for VoiceOver, so the visible text stays silent.
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 52, alignment: .leading)
                .accessibilityHidden(true)
            Slider(value: value, in: range)
                .accessibilityLabel(title)
        }
    }
}
