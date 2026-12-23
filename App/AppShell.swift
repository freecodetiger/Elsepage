import Combine
import LibraryCore
import ReaderCore
import SwiftUI
import UIKit

struct AppShell: View {
    @Bindable var library: LibraryModel
    @Bindable var thoughts: ThoughtsModel
    @Bindable var myMind: MyMindModel
    @Bindable var settings: SettingsRootModel
    @Bindable var achievements: AchievementModel
    @Bindable var appModel: AppModel
    @State private var selection: AppTab = {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "-debug-tab"), args.indices.contains(index + 1) {
            switch args[index + 1] {
            case "thoughts", "mind": return .mind
            case "mymind": return .myMind
            default: break
            }
        }
        #endif
        return .library
    }()
    @State private var readerDestination: ReaderDestination?
    @State private var importRequested = false
    @State private var keyboardVisible = false
    /// The shelf reader is pushed inside `LibraryView`'s NavigationStack, so the
    /// shell cannot see it through `readerDestination`. This flag lets the shelf
    /// tell the shell to give the reader the whole screen (see `bottomBar`).
    @State private var shelfReaderVisible = false
    /// Continuous `[0, 1]` depth-of-field focus progress from `LibraryView`, used
    /// to fade the bottom split bar out smoothly without changing `safeAreaInset`.
    @State private var shelfFocusProgress: CGFloat = 0

    var body: some View {
        TabView(selection: $selection) {
            LibraryView(
                model: library,
                settings: settings,
                achievements: achievements,
                importRequest: $importRequested,
                readerVisible: $shelfReaderVisible,
                focusProgress: $shelfFocusProgress
            )
            .toolbar(.hidden, for: .tabBar)
            .tabItem { Label(AppTab.library.title, systemImage: AppTab.library.symbol) }
            .tag(AppTab.library)

            ThoughtsView(
                model: thoughts,
                settings: settings,
                bookCover: { library.cover(for: $0) },
                loadBookCover: { await library.loadCover(for: $0) }
            ) { book, locator in
                readerDestination = .init(book: book, locator: locator)
            }
            .toolbar(.hidden, for: .tabBar)
            .tabItem { Label(AppTab.mind.title, systemImage: AppTab.mind.symbol) }
            .tag(AppTab.mind)

            MyMindView(
                model: myMind,
                settings: settings,
                achievements: achievements,
                bookCover: { library.cover(for: $0) },
                loadBookCover: { await library.loadCover(for: $0) }
            ) { book, locator in
                readerDestination = .init(book: book, locator: locator)
            }
            .toolbar(.hidden, for: .tabBar)
            .tabItem { Label(AppTab.myMind.title, systemImage: AppTab.myMind.symbol) }
            .tag(AppTab.myMind)
        }
        .tint(.elsepageInteractive)
        .onChange(of: selection) { old, new in
            guard old != new else { return }
            Perf.shared.noteTabSwitch(
                from: old.perfName,
                to: new.perfName,
                frameKey: new.frameKey
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: .reflectionArchiveDidChange)) { _ in
            thoughts.markNeedsRefresh()
            myMind.markNeedsRefresh()
            Task { await thoughts.reloadIfNeeded() }
        }
        // The system tab bar is a single capsule. The native split bar below
        // keeps a real UITabBar (system glass + selection lens) and puts the
        // compose button beside it, only on the shelf.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // A full-screen reader owns the whole screen: no app tab bar, no
            // compose button, no reserved bottom inset. The push path reports
            // through `shelfReaderVisible`; the cover path through
            // `readerDestination`.
            if !keyboardVisible, !shelfReaderVisible, readerDestination == nil {
                let isLibraryFocused = selection == .library && shelfFocusProgress > 0.01
                bottomBar
                    .opacity(selection == .library ? Double(max(0, 1 - shelfFocusProgress)) : 1)
                    .offset(y: selection == .library ? 12 * shelfFocusProgress : 0)
                    .allowsHitTesting(!(selection == .library && shelfFocusProgress > 0.05))
                    .accessibilityHidden(isLibraryFocused)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardVisible = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardVisible = false
        }
        .fullScreenCover(item: $readerDestination) { destination in
            ReaderScreen(
                model: library.readerModel(for: destination.book, locator: destination.locator),
                achievements: achievements,
                settings: settings,
                onReflectionSaved: { selection = .library }
            )
        }
        // A document imported via "用 ReadLoop 打开" lands on 书架 so the result is visible.
        .onChange(of: appModel.openLibraryAfterExternalImport) { _, shouldOpen in
            guard shouldOpen else { return }
            selection = .library
            appModel.openLibraryAfterExternalImport = false
        }
        // First-launch onboarding (PRD §11): 导入第一本书 → 配置 Provider →
        // 指向第一次阅读。Full-screen over the tab shell; completion writes the
        // flag via AppModel, and "打开刚导入的书" hands the book straight to the reader.
        .fullScreenCover(item: $appModel.onboarding) { onboarding in
            OnboardingView(model: onboarding) { book in
                appModel.completeOnboarding()
                if let book {
                    readerDestination = .init(book: book, locator: nil)
                } else {
                    selection = .library
                }
            }
        }
    }

    @ViewBuilder
    private var bottomBar: some View {
        if #available(iOS 26.0, *) {
            NativeSplitTabBar(
                selection: $selection,
                showsCompose: selection == .library,
                isDeleteTarget: library.isDraggingBook,
                onImport: openImport,
                onTrashFrameChange: reportTrashFrame
            )
            .padding(.leading, 8)
            .padding(.trailing, 12)
        } else {
            ElsepageMaterialTabBar(
                selection: $selection,
                showsCompose: selection == .library,
                isDeleteTarget: library.isDraggingBook,
                onImport: openImport,
                onTrashFrameChange: reportTrashFrame
            )
        }
    }

    /// The bar draws the reorder drag's delete target (the compose button).
    /// Its frame is reported from layout, not from a view update, so the write
    /// is hopped to the next run loop turn.
    private func reportTrashFrame(_ frame: CGRect) {
        Task { @MainActor in library.trashZoneFrame = frame }
    }

    private func openImport() {
        selection = .library
        importRequested = true
    }
}

// MARK: - iOS 26 native split bar

/// A real `UITabBar` plus a real glass `UIButton`, mirroring the T3 Code iOS
/// layout. The tab bar keeps its system glass and selection lens; the compose
/// button is measured against the actual tab-button row. The tab bar's trailing
/// area is reserved permanently, so hiding compose never moves the glass.
private struct NativeSplitTabBar: UIViewRepresentable {
    @Binding var selection: AppTab
    let showsCompose: Bool
    let isDeleteTarget: Bool
    let onImport: () -> Void
    let onTrashFrameChange: (CGRect) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeUIView(context: Context) -> ElsepageSplitBarHost {
        let host = ElsepageSplitBarHost()
        host.tabBar.delegate = context.coordinator
        host.onCompose = onImport
        host.onComposeFrameChange = onTrashFrameChange
        host.setSelection(selection)
        host.setShowsCompose(showsCompose)
        host.setDeleteTarget(isDeleteTarget)
        return host
    }

    func updateUIView(_ host: ElsepageSplitBarHost, context: Context) {
        context.coordinator.parent = self
        host.onCompose = onImport
        host.onComposeFrameChange = onTrashFrameChange
        host.setSelection(selection)
        host.setShowsCompose(showsCompose)
        host.setDeleteTarget(isDeleteTarget)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: ElsepageSplitBarHost, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? UIScreen.main.bounds.width, height: 64)
    }

    final class Coordinator: NSObject, UITabBarDelegate {
        var parent: NativeSplitTabBar

        init(_ parent: NativeSplitTabBar) {
            self.parent = parent
        }

        func tabBar(_ tabBar: UITabBar, didSelect item: UITabBarItem) {
            guard AppTab.all.indices.contains(item.tag) else { return }
            let tab = AppTab.all[item.tag]
            guard tab != parent.selection else { return }
            Perf.shared.event("tab.tap \(tab.perfName)")
            parent.selection = tab
            MainActor.assumeIsolated { Haptics.tabSwitched() }
        }
    }
}

/// A plain UIButton whose accessibility activation also sends the touch action,
/// so VoiceOver (and automation) can open the importer the same way a tap does.
private final class ElsepageComposeButton: UIButton {
    override func accessibilityActivate() -> Bool {
        sendActions(for: .touchUpInside)
        return true
    }
}

private final class ElsepageSplitBarHost: UIView {
    let tabBar = ElsepageNativeTabBar()
    private let composeButton = ElsepageComposeButton(type: .system)
    private let tabs = AppTab.all
    private var showsCompose = false
    private var isDeleteTarget = false
    private var reportedComposeFrame: CGRect = .zero
    private var selection: AppTab = .library
    var onCompose: (() -> Void)?
    /// Reports the compose button's window frame so the shelf's drag gesture
    /// can resolve a drop on it. Fires from layout, not from a view update.
    var onComposeFrameChange: ((CGRect) -> Void)?
    private lazy var tabBarLeading = tabBar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 32)
    private lazy var tabBarTrailing = tabBar.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -32)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear

        tabBar.itemPositioning = .fill
        if #available(iOS 17.0, *) {
            tabBar.traitOverrides.horizontalSizeClass = .compact
        }
        tabBar.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tabBar)
        NSLayoutConstraint.activate([
            tabBarLeading,
            tabBarTrailing,
            tabBar.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
        tabBar.onContentLayout = { [weak self] frame in
            self?.layoutCompose(alongside: frame)
        }

        composeButton.accessibilityLabel = "导入 EPUB"
        composeButton.addTarget(self, action: #selector(composeTapped), for: .touchUpInside)
        composeButton.isHidden = true
        addSubview(composeButton)

        configureCompose()
        configureItems()
        setSelection(selection)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setSelection(_ tab: AppTab) {
        selection = tab
        guard let index = tabs.firstIndex(of: tab),
              let items = tabBar.items,
              items.indices.contains(index) else { return }
        if tabBar.selectedItem !== items[index] {
            tabBar.selectedItem = items[index]
        }
    }

    func setShowsCompose(_ shows: Bool) {
        guard showsCompose != shows else { return }
        showsCompose = shows
        composeButton.isHidden = !shows
        // Keep the tab bar capsule width constant (width - 64pt) across tabs,
        // shifting smoothly to exact horizontal center (+32 / -32) when the
        // shelf-only compose orb is hidden.
        tabBarLeading.constant = shows ? 0 : 32
        tabBarTrailing.constant = shows ? -64 : -32
        Perf.shared.event("tabbar.setShowsCompose shows=\(shows)")
        let updateLayout = {
            self.layoutIfNeeded()
        }
        if window != nil, !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(
                withDuration: 0.18,
                delay: 0,
                usingSpringWithDamping: 0.92,
                initialSpringVelocity: 0,
                options: [.beginFromCurrentState, .allowUserInteraction],
                animations: updateLayout
            )
        } else {
            updateLayout()
        }
        if shows {
            setNeedsLayout()
            tabBar.setNeedsLayout()
            tabBar.layoutIfNeeded()
        } else {
            composeButton.frame = .zero
            reportComposeFrame()
        }
    }

    /// While a dragged cover hovers the button it becomes the delete target.
    fileprivate func setDeleteTarget(_ isTarget: Bool) {
        guard isDeleteTarget != isTarget else { return }
        isDeleteTarget = isTarget
        applyComposeAppearance()
    }

    private func configureItems() {
        tabBar.items = tabs.enumerated().map { index, tab in
            let item = UITabBarItem(
                title: nil,
                image: UIImage(systemName: tab.symbol),
                tag: index
            )
            item.selectedImage = UIImage(systemName: tab.selectedSymbol)
            item.accessibilityLabel = tab.title
            item.accessibilityIdentifier = "elsepage-tab-\(index)"
            return item
        }
        tabBar.tintColor = .label
        tabBar.unselectedItemTintColor = .secondaryLabel
    }

    @objc private func composeTapped() {
        onCompose?()
    }

    private func configureCompose() {
        var configuration: UIButton.Configuration
        if #available(iOS 26.0, *) {
            configuration = .glass()
        } else {
            configuration = .gray()
        }
        configuration.cornerStyle = .capsule
        composeButton.configuration = configuration
        applyComposeAppearance()
    }

    private func applyComposeAppearance() {
        guard var configuration = composeButton.configuration else { return }
        // Liquid Glass ignores `baseForegroundColor` for symbol images, so the
        // delete target carries its own tint while the normal "+" stays neutral.
        if isDeleteTarget {
            let danger = UIColor(Color.elsepageDanger)
            configuration.image = UIImage(systemName: "trash")?.withTintColor(danger, renderingMode: .alwaysOriginal)
            configuration.baseForegroundColor = danger
            composeButton.tintColor = danger
        } else {
            configuration.image = UIImage(systemName: "plus")
            configuration.baseForegroundColor = .label
            composeButton.tintColor = .label
        }
        composeButton.configuration = configuration
        composeButton.accessibilityLabel = isDeleteTarget ? "删除正在拖动的书" : "导入 EPUB"
    }

    private func layoutCompose(alongside frame: CGRect) {
        guard showsCompose, frame.height > 0 else { return }
        let row = convert(frame, from: tabBar)
        let size = row.height + 8
        composeButton.frame = CGRect(
            x: row.maxX + 16,
            y: row.midY - size / 2,
            width: size,
            height: size
        )
        reportComposeFrame()
    }

    /// Converted to the window, the space SwiftUI's `.global` uses. Before the
    /// host is in a window the conversion returns local coordinates, so
    /// reporting waits for `didMoveToWindow`.
    private func reportComposeFrame() {
        guard window != nil else { return }
        let frame = showsCompose ? composeButton.convert(composeButton.bounds, to: nil) : .zero
        guard frame != reportedComposeFrame else { return }
        reportedComposeFrame = frame
        onComposeFrameChange?(frame)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        layoutIfNeeded()
        reportComposeFrame()
    }
}

/// The tab bar's laid-out item row is private to UIKit. Read the real tab
/// buttons (ignoring the enlarged glass-lens copy) so compose can sit exactly
/// beside the floating glass, as T3 Code does.
private final class ElsepageNativeTabBar: UITabBar {
    var onContentLayout: ((CGRect) -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        let identified = tabButtons(in: self) {
            $0.accessibilityIdentifier?.hasPrefix("elsepage-tab-") == true
        }
        let candidates = identified.isEmpty ? tabButtons(in: self) { _ in true } : identified
        let buttons = candidates.filter {
            let size = convert($0.bounds, from: $0).size
            return abs(size.width - $0.bounds.width) < 1 && abs(size.height - $0.bounds.height) < 1
        }
        let row = buttons.reduce(CGRect.null) { $0.union(convert($1.bounds, from: $1)) }
        if !row.isNull {
            onContentLayout?(row)
        }
    }

    private func tabButtons(in view: UIView, matching match: (UIView) -> Bool) -> [UIView] {
        view.subviews.filter { !$0.isHidden }.flatMap { subview in
            if subview is UIControl, match(subview) { return [subview] }
            return tabButtons(in: subview, matching: match)
        }
    }
}

// MARK: - iOS 18 / Reduce Transparency fallback

/// The same split geometry with a material capsule instead of Liquid Glass.
/// Compose occupies a reserved slot even when hidden, so the capsule never
/// changes width or position.
private struct ElsepageMaterialTabBar: View {
    @Binding var selection: AppTab
    let showsCompose: Bool
    let isDeleteTarget: Bool
    let onImport: () -> Void
    let onTrashFrameChange: (CGRect) -> Void

    var body: some View {
        HStack(spacing: 10) {
            if !showsCompose {
                Color.clear
                    .frame(width: 28, height: 56)
                    .accessibilityHidden(true)
            }
            HStack(spacing: 0) {
                tabButton(.library)
                tabButton(.mind)
                tabButton(.myMind)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .elsepageMaterial(Capsule())

            if showsCompose {
                Button(action: onImport) {
                    Image(systemName: isDeleteTarget ? "trash" : "plus")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(isDeleteTarget ? ElsepageColor.danger : Color.primary)
                        .frame(width: 56, height: 56)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isDeleteTarget ? "删除正在拖动的书" : "导入 EPUB")
                .elsepageMaterial(Circle())
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                    onTrashFrameChange(frame)
                }
            } else {
                Color.clear
                    .frame(width: 28, height: 56)
                    .accessibilityHidden(true)
                    .onAppear { onTrashFrameChange(.zero) }
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .padding(.bottom, 8)
    }

    private func tabButton(_ tab: AppTab) -> some View {
        let isSelected = selection == tab
        return Button {
            guard selection != tab else { return }
            Perf.shared.event("tab.tap \(tab.perfName)")
            selection = tab
            Haptics.tabSwitched()
        } label: {
            Image(systemName: isSelected ? tab.selectedSymbol : tab.symbol)
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(isSelected ? Color.primary : Color.elsepageTextSecondary)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(Color.primary.opacity(0.08))
                            .frame(width: 52, height: 36)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct ElsepageMaterial<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(Color.elsepageSurface, in: shape)
                .overlay(shape.stroke(Color.elsepageBorder, lineWidth: 0.5))
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.elsepageBorder.opacity(0.6), lineWidth: 0.5))
                .shadow(color: Color.black.opacity(0.10), radius: 12, y: 4)
        }
    }
}

private extension View {
    func elsepageMaterial<S: Shape>(_ shape: S) -> some View {
        modifier(ElsepageMaterial(shape: shape))
    }
}

// MARK: - Shared

private struct ReaderDestination: Identifiable {
    let id = UUID()
    let book: Book
    let locator: BookLocator?
}

private enum AppTab: Hashable {
    case library
    case mind
    case myMind

    static let all: [AppTab] = [.library, .mind, .myMind]

    var title: String {
        switch self {
        case .library: "书架"
        case .mind: "想法"
        case .myMind: "我的"
        }
    }

    var symbol: String {
        switch self {
        case .library: "books.vertical"
        case .mind: "book.pages"
        case .myMind: "tray.full"
        }
    }

    var selectedSymbol: String {
        switch self {
        case .library: "books.vertical.fill"
        case .mind: "book.pages.fill"
        case .myMind: "tray.full.fill"
        }
    }

    var perfName: String {
        switch self {
        case .library: "library"
        case .mind: "thoughts"
        case .myMind: "mymind"
        }
    }

    var frameKey: Perf.Key {
        switch self {
        case .library: .tabSwitchToLibrary
        case .mind: .tabSwitchToThoughts
        case .myMind: .tabSwitchToMyMind
        }
    }
}
