import LibraryCore
import SwiftUI
import UIKit

/// Captures each book spine's frame in the shared bookcase viewport coordinate space
/// so `FocusedBookOverlay` can pull a book directly out of its physical shelf slot.
private struct SpineFramesPreferenceKey: PreferenceKey {
    static let defaultValue: [BookID: CGRect] = [:]
    static func reduce(value: inout [BookID: CGRect], nextValue: () -> [BookID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Captures each tier's vertical band in the bookcase viewport coordinate space for
/// reliable cross-row drag hit-testing (`index == rows.count` represents the new bottom tier).
private struct ShelfRowFramesPreferenceKey: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct ActiveBookDrag {
    let book: Book
    let sourceRow: Int
    let spineWidth: CGFloat
    let spineHeight: CGFloat
    let baseColor: UIColor
    var currentLocation: CGPoint
    var hoveredRow: Int?
    var hoveredFits: Bool = true
}

/// Multi-tier, finite-width wooden library bookcase with:
/// - Pale oak / white ash (light) and strict monochrome matte charcoal timber (dark)
/// - Thickness-governed row capacity (`34–48pt` spines, `168–196pt` trim heights)
/// - Persistent physical layout with long-press drag to any target tier's rightmost slot
/// - Warning haptic + "这一层放不下" pill + bounce-back when a target tier is full
/// - Smooth scroll + indicator arrow for newly imported and search-located books
struct LibraryBookcaseView: View {
    static let viewportSpaceName = "elsepage.bookcase.viewport"

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Bindable var model: LibraryModel
    let focusedBookID: BookID?
    let pendingReflectionBookID: BookID?
    let viewportSize: CGSize
    let onSelectBook: (Book, CGRect) -> Void
    let onRequestMoveSheet: (Book) -> Void
    let onRequestDelete: (Book) -> Void
    let onPresentPendingReflection: () -> Void

    @State private var spineFrames: [BookID: CGRect] = [:]
    @State private var rowFrames: [Int: CGRect] = [:]
    @State private var activeDrag: ActiveBookDrag?
    @State private var lastRejectedRow: Int?
    @State private var hasPerformedInitialScroll = false
    @State private var highlightDismissTask: Task<Void, Never>?
    @State private var edgeScrollTask: Task<Void, Never>?
    @State private var lastAutoScrolledRow: Int?

    private var isDark: Bool { colorScheme == .dark }
    private var usableRowWidth: Double {
        BookSpineMetrics.usableRowWidth(forViewportWidth: Double(viewportSize.width))
    }

    var body: some View {
        let layout = model.bookcaseLayout
        let lookup = model.booksByID
        let lastReadID = model.lastReadBook?.id
        let highlightedID = model.highlightedBook?.bookID

        ScrollViewReader { proxy in
            ZStack {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        cabinetTopRail

                        LazyVStack(spacing: 0) {
                            ForEach(Array(layout.rows.enumerated()), id: \.offset) { rowIndex, bookIDs in
                                let rowBooks = bookIDs.compactMap { lookup[$0] }
                                shelfTier(
                                    rowIndex: rowIndex,
                                    rowBooks: rowBooks,
                                    lookup: lookup,
                                    lastReadID: lastReadID,
                                    highlightedID: highlightedID
                                )
                                .id(Self.rowAnchorID(rowIndex))
                            }

                            // When dragging a book, smoothly reveal a "new bottom tier" drop zone.
                            if let drag = activeDrag {
                                newTierDropZone(
                                    rowIndex: layout.rows.count,
                                    drag: drag
                                )
                                .id(Self.rowAnchorID(layout.rows.count))
                                .transition(.opacity.combined(with: .move(edge: .bottom)))
                            } else if layout.rows.count < 2 {
                                // Gentle empty tier below small 1-tier collections so the
                                // bookcase reads as a real personal cabinet waiting to grow.
                                emptyDecorativeTier
                            }
                        }

                        if let pendingID = pendingReflectionBookID,
                           let pendingBook = lookup[pendingID],
                           focusedBookID == nil {
                            pendingReflectionBanner(for: pendingBook)
                                .padding(.top, 20)
                                .padding(.horizontal, CGFloat(BookSpineMetrics.cabinetOuterMargin))
                        }
                    }
                    .padding(.top, 76)
                    .padding(.bottom, 132)
                    .frame(maxWidth: .infinity)
                }
                .scrollDisabled(activeDrag != nil)
                .coordinateSpace(name: Self.viewportSpaceName)
                .onPreferenceChange(SpineFramesPreferenceKey.self) { frames in
                    spineFrames = frames
                }
                .onPreferenceChange(ShelfRowFramesPreferenceKey.self) { frames in
                    rowFrames = frames
                }

                // Floating lifted book spine following the user's finger during cross-row drag.
                if let drag = activeDrag {
                    floatingDraggedSpine(drag)
                        .allowsHitTesting(false)
                }
            }
            .onAppear {
                model.reconcileBookcaseLayout(usableWidth: usableRowWidth)
                performInitialScrollIfNeeded(proxy: proxy)
            }
            .onChange(of: viewportSize.width) { _, newWidth in
                let usable = BookSpineMetrics.usableRowWidth(forViewportWidth: Double(newWidth))
                model.reconcileBookcaseLayout(usableWidth: usable)
            }
            .onChange(of: model.highlightedBook) { _, highlight in
                handleHighlightChange(highlight, proxy: proxy)
            }
            .onChange(of: activeDrag?.currentLocation) { _, point in
                updateEdgeAutoScroll(point: point, proxy: proxy, totalRows: layout.rows.count)
            }
            .onDisappear {
                highlightDismissTask?.cancel()
                edgeScrollTask?.cancel()
            }
        }
    }

    static func rowAnchorID(_ index: Int) -> String {
        "bookcase-row-\(index)"
    }

    // MARK: - Cabinet Joinery

    private var cabinetTopRail: some View {
        HStack(spacing: 0) {
            Spacer().frame(width: CGFloat(BookSpineMetrics.cabinetOuterMargin))
            ZStack {
                ShelfWoodPalette.woodPlankFront(dark: isDark)
                Image(uiImage: ShelfWoodTextureCache.horizontal(dark: isDark))
                    .resizable(resizingMode: .tile)
            }
            .frame(height: 10)
            .clipShape(
                UnevenRoundedRectangle(
                    topLeadingRadius: 4,
                    bottomLeadingRadius: 0,
                    bottomTrailingRadius: 0,
                    topTrailingRadius: 4
                )
            )
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(ShelfWoodPalette.woodBevelHighlight(dark: isDark))
                    .frame(height: 0.75)
                    .padding(.horizontal, 1)
            }
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(ShelfWoodPalette.woodEdgeShadow(dark: isDark))
                    .frame(height: 0.5)
            }
            Spacer().frame(width: CGFloat(BookSpineMetrics.cabinetOuterMargin))
        }
    }

    private func sideStile(height: CGFloat, isLeading: Bool) -> some View {
        ZStack {
            ShelfWoodPalette.woodSideStile(dark: isDark)
            Image(uiImage: ShelfWoodTextureCache.vertical(dark: isDark))
                .resizable(resizingMode: .tile)
        }
        .frame(width: CGFloat(BookSpineMetrics.sideStileWidth), height: height)
        .overlay(alignment: isLeading ? .trailing : .leading) {
            Rectangle()
                .fill(ShelfWoodPalette.woodEdgeShadow(dark: isDark))
                .frame(width: 0.5)
        }
    }

    private var woodPlank: some View {
        VStack(spacing: 0) {
            // Top horizontal bevel catching overhead room light
            Rectangle()
                .fill(ShelfWoodPalette.woodPlankTop(dark: isDark))
                .frame(height: 3)
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(ShelfWoodPalette.woodBevelHighlight(dark: isDark))
                        .frame(height: 0.5)
                }

            // Vertical front grain face of the plank
            ZStack {
                ShelfWoodPalette.woodPlankFront(dark: isDark)
                Image(uiImage: ShelfWoodTextureCache.horizontal(dark: isDark))
                    .resizable(resizingMode: .tile)
            }
            .frame(height: CGFloat(BookSpineMetrics.plankThickness) - 3)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(ShelfWoodPalette.woodEdgeShadow(dark: isDark))
                    .frame(height: 0.5)
            }
        }
        .frame(height: CGFloat(BookSpineMetrics.plankThickness))
    }

    // MARK: - Shelf Tier

    @ViewBuilder
    private func shelfTier(
        rowIndex: Int,
        rowBooks: [Book],
        lookup: [BookID: Book],
        lastReadID: BookID?,
        highlightedID: BookID?
    ) -> some View {
        let compartmentHeight = CGFloat(BookSpineMetrics.compartmentHeight)
        let totalRowHeight = compartmentHeight + CGFloat(BookSpineMetrics.plankThickness)
        let usedWidth = model.bookcaseLayout.usedWidth(forRow: rowIndex, booksByID: lookup)
        let remaining = model.bookcaseLayout.remainingWidth(
            forRow: rowIndex,
            booksByID: lookup,
            usableRowWidth: usableRowWidth
        )
        // Cross-device narrow-screen safety clamp (preserves persisted row membership).
        let fitScale: CGFloat = usedWidth > usableRowWidth && usedWidth > 0
            ? CGFloat(usableRowWidth / usedWidth)
            : 1.0

        let isHovered = activeDrag?.hoveredRow == rowIndex && activeDrag?.sourceRow != rowIndex
        let hoveredFits = activeDrag?.hoveredFits ?? true
        let showValidPreview = isHovered && hoveredFits
        let showFullRejection = isHovered && !hoveredFits
        let showBookend = !rowBooks.isEmpty
            && !showValidPreview
            && remaining >= BookSpineMetrics.bookendMinRemainingWidth

        HStack(spacing: 0) {
            Spacer().frame(width: CGFloat(BookSpineMetrics.cabinetOuterMargin))
            sideStile(height: totalRowHeight, isLeading: true)

            VStack(spacing: 0) {
                ZStack(alignment: .bottomLeading) {
                    // Recessed matte cabinet backboard
                    ShelfWoodPalette.bookcaseBackboard(dark: isDark)

                    // Soft cast shadow from the plank above
                    VStack(spacing: 0) {
                        LinearGradient(
                            colors: [ShelfWoodPalette.woodCastShadow(dark: isDark), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 18)
                        Spacer(minLength: 0)
                    }

                    // Subtle side-stile inner AO shadows
                    HStack(spacing: 0) {
                        LinearGradient(
                            colors: [Color.black.opacity(isDark ? 0.35 : 0.08), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: 6)
                        Spacer(minLength: 0)
                        LinearGradient(
                            colors: [.clear, Color.black.opacity(isDark ? 0.35 : 0.08)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: 6)
                    }

                    // Books sitting flush on the shelf plank + optional end bookend / drop ghost
                    HStack(alignment: .bottom, spacing: CGFloat(BookSpineMetrics.bookGap) * fitScale) {
                        ForEach(Array(rowBooks.enumerated()), id: \.element.id) { colIndex, book in
                            let spineW = CGFloat(BookSpineMetrics.width(for: book)) * fitScale
                            let spineH = CGFloat(BookSpineMetrics.height(for: book))
                            let isExtracted = focusedBookID == book.id
                            let isDragged = activeDrag?.book.id == book.id
                            let baseColor = resolvedSpineColor(for: book)

                            spineSlot(
                                book: book,
                                rowIndex: rowIndex,
                                colIndex: colIndex,
                                spineWidth: spineW,
                                spineHeight: spineH,
                                baseColor: baseColor,
                                isLastRead: lastReadID == book.id,
                                isHiddenInSlot: isExtracted || isDragged,
                                isHighlighted: highlightedID == book.id
                            )
                        }

                        if showValidPreview, let drag = activeDrag {
                            validDropGhostSlot(width: drag.spineWidth * fitScale, height: drag.spineHeight)
                                .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .bottom)))
                        } else if showBookend {
                            matteBookend
                                .padding(.leading, 0.5)
                        }
                    }
                    .padding(.horizontal, CGFloat(BookSpineMetrics.innerRowPadding))
                    .frame(maxWidth: .infinity, alignment: .leading)

                    // Rejection tint & crisp Chinese feedback pill when hovering over a full tier
                    if showFullRejection {
                        fullTierRejectionOverlay
                            .transition(.opacity)
                    }
                }
                .frame(height: compartmentHeight)
                .clipped()

                woodPlank
            }

            sideStile(height: totalRowHeight, isLeading: false)
            Spacer().frame(width: CGFloat(BookSpineMetrics.cabinetOuterMargin))
        }
        .background {
            GeometryReader { geo in
                Color.clear.preference(
                    key: ShelfRowFramesPreferenceKey.self,
                    value: [rowIndex: geo.frame(in: .named(Self.viewportSpaceName))]
                )
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: showValidPreview)
        .animation(reduceMotion ? nil : .snappy(duration: 0.20), value: showFullRejection)
    }

    private func spineSlot(
        book: Book,
        rowIndex: Int,
        colIndex: Int,
        spineWidth: CGFloat,
        spineHeight: CGFloat,
        baseColor: UIColor,
        isLastRead: Bool,
        isHiddenInSlot: Bool,
        isHighlighted: Bool
    ) -> some View {
        let dragGesture = LongPressGesture(minimumDuration: 0.28)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.viewportSpaceName)))
            .onChanged { value in
                switch value {
                case .first(true):
                    break
                case .second(true, let drag):
                    if activeDrag == nil {
                        // Book lifted from shelf
                        model.clearHighlight()
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        let fallbackCenter = spineFrames[book.id].map { CGPoint(x: $0.midX, y: $0.midY) }
                            ?? drag?.location ?? .zero
                        activeDrag = ActiveBookDrag(
                            book: book,
                            sourceRow: rowIndex,
                            spineWidth: spineWidth,
                            spineHeight: spineHeight,
                            baseColor: baseColor,
                            currentLocation: drag?.location ?? fallbackCenter,
                            hoveredRow: rowIndex,
                            hoveredFits: true
                        )
                        lastRejectedRow = nil
                    }
                    if let point = drag?.location {
                        updateDragHover(at: point)
                    }
                default:
                    break
                }
            }
            .onEnded { _ in
                finishDrag()
            }

        return BookSpineView(
            book: book,
            spineWidth: spineWidth,
            spineHeight: spineHeight,
            baseColor: baseColor,
            progress: model.progress(for: book) ?? 0,
            isLastRead: isLastRead,
            isHiddenInSlot: isHiddenInSlot,
            isHighlighted: isHighlighted,
            hasPendingReflection: pendingReflectionBookID == book.id,
            rowNumber: rowIndex + 1,
            columnNumber: colIndex + 1
        )
        .zIndex(isLastRead ? 2 : (isHighlighted ? 3 : 1))
        .contentShape(Rectangle())
        .background {
            GeometryReader { geo in
                Color.clear.preference(
                    key: SpineFramesPreferenceKey.self,
                    value: [book.id: geo.frame(in: .named(Self.viewportSpaceName))]
                )
            }
        }
        .onTapGesture {
            guard activeDrag == nil else { return }
            model.clearHighlight()
            let frame = spineFrames[book.id] ?? CGRect(
                x: viewportSize.width / 2 - spineWidth / 2,
                y: viewportSize.height / 2 - spineHeight / 2,
                width: spineWidth,
                height: spineHeight
            )
            onSelectBook(book, frame)
        }
        .simultaneousGesture(dragGesture)
        .accessibilityAction(named: "抽出查看封面") {
            let frame = spineFrames[book.id] ?? .zero
            onSelectBook(book, frame)
        }
        .accessibilityAction(named: "移至其他书架层") {
            onRequestMoveSheet(book)
        }
        .accessibilityAction(named: "从书架移除") {
            onRequestDelete(book)
        }
        .task(id: book.id) {
            await model.loadCover(for: book)
        }
    }

    private var matteBookend: some View {
        ZStack(alignment: .bottomLeading) {
            // Horizontal base tongue resting on the plank
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(ShelfWoodPalette.bookendFill(dark: isDark))
                .frame(width: 20, height: 2.5)
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(ShelfWoodPalette.bookendHighlight(dark: isDark))
                        .frame(height: 0.5)
                }

            // Vertical upright plate supporting the last book
            UnevenRoundedRectangle(
                topLeadingRadius: 1.5,
                bottomLeadingRadius: 0.5,
                bottomTrailingRadius: 0.5,
                topTrailingRadius: 1.5
            )
            .fill(ShelfWoodPalette.bookendFill(dark: isDark))
            .frame(width: 5, height: 84)
            .overlay(alignment: .leading) {
                Rectangle()
                    .fill(ShelfWoodPalette.bookendHighlight(dark: isDark))
                    .frame(width: 0.75)
            }
        }
        .shadow(color: Color.black.opacity(isDark ? 0.35 : 0.12), radius: 2, x: 1, y: 1)
        .accessibilityHidden(true)
    }

    private func validDropGhostSlot(width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous)
            .fill(ShelfWoodPalette.dropZoneValidFill(dark: isDark))
            .overlay {
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .strokeBorder(
                        ShelfWoodPalette.dropZoneValidStroke(dark: isDark),
                        style: StrokeStyle(lineWidth: 1.25, dash: [4, 3])
                    )
            }
            .frame(width: width, height: height)
            .accessibilityHidden(true)
    }

    private var fullTierRejectionOverlay: some View {
        ZStack {
            Rectangle()
                .fill(ShelfWoodPalette.dropZoneFullFill(dark: isDark))
                .overlay {
                    Rectangle()
                        .strokeBorder(
                            ShelfWoodPalette.dropZoneFullStroke(dark: isDark),
                            style: StrokeStyle(lineWidth: 1.25, dash: [5, 4])
                        )
                }

            Text("这一层放不下")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(ShelfWoodPalette.dropZoneFullLabel(dark: isDark))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay {
                    Capsule().stroke(ShelfWoodPalette.dropZoneFullStroke(dark: isDark).opacity(0.6), lineWidth: 0.75)
                }
        }
        .allowsHitTesting(false)
    }

    private func newTierDropZone(rowIndex: Int, drag: ActiveBookDrag) -> some View {
        let isHovered = drag.hoveredRow == rowIndex
        let zoneHeight: CGFloat = 96
        let totalHeight = zoneHeight + CGFloat(BookSpineMetrics.plankThickness)

        return HStack(spacing: 0) {
            Spacer().frame(width: CGFloat(BookSpineMetrics.cabinetOuterMargin))
            sideStile(height: totalHeight, isLeading: true)
                .opacity(0.65)

            VStack(spacing: 0) {
                ZStack {
                    ShelfWoodPalette.bookcaseBackboard(dark: isDark)
                        .opacity(0.65)

                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isHovered ? ShelfWoodPalette.dropZoneValidFill(dark: isDark) : .clear)
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(
                                    isHovered
                                        ? ShelfWoodPalette.dropZoneValidStroke(dark: isDark)
                                        : ElsepageColor.border,
                                    style: StrokeStyle(lineWidth: 1.25, dash: [5, 4])
                                )
                        }
                        .padding(10)

                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.system(size: 12, weight: .medium))
                        Text("放到新的一层")
                            .font(.system(size: 13, weight: .regular))
                    }
                    .foregroundStyle(
                        isHovered
                            ? ShelfWoodPalette.locatorAccent(dark: isDark)
                            : ElsepageColor.textSecondary
                    )
                }
                .frame(height: zoneHeight)

                woodPlank.opacity(0.65)
            }

            sideStile(height: totalHeight, isLeading: false)
                .opacity(0.65)
            Spacer().frame(width: CGFloat(BookSpineMetrics.cabinetOuterMargin))
        }
        .background {
            GeometryReader { geo in
                Color.clear.preference(
                    key: ShelfRowFramesPreferenceKey.self,
                    value: [rowIndex: geo.frame(in: .named(Self.viewportSpaceName))]
                )
            }
        }
    }

    private var emptyDecorativeTier: some View {
        let compartmentHeight: CGFloat = 156
        let totalHeight = compartmentHeight + CGFloat(BookSpineMetrics.plankThickness)
        return HStack(spacing: 0) {
            Spacer().frame(width: CGFloat(BookSpineMetrics.cabinetOuterMargin))
            sideStile(height: totalHeight, isLeading: true)

            VStack(spacing: 0) {
                ZStack {
                    ShelfWoodPalette.bookcaseBackboard(dark: isDark)
                    VStack(spacing: 0) {
                        LinearGradient(
                            colors: [ShelfWoodPalette.woodCastShadow(dark: isDark), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 18)
                        Spacer(minLength: 0)
                    }
                }
                .frame(height: compartmentHeight)

                woodPlank
            }

            sideStile(height: totalHeight, isLeading: false)
            Spacer().frame(width: CGFloat(BookSpineMetrics.cabinetOuterMargin))
        }
        .accessibilityHidden(true)
    }

    private func floatingDraggedSpine(_ drag: ActiveBookDrag) -> some View {
        let texture = ShelfSpineTextureCache.texture(
            for: drag.book,
            baseColor: drag.baseColor,
            width: drag.spineWidth,
            height: drag.spineHeight,
            dark: isDark
        )
        return Image(uiImage: texture)
            .resizable()
            .frame(width: drag.spineWidth, height: drag.spineHeight)
            .scaleEffect(1.06)
            .shadow(color: Color.black.opacity(isDark ? 0.65 : 0.28), radius: 14, x: 0, y: 10)
            .position(drag.currentLocation)
    }

    private func pendingReflectionBanner(for book: Book) -> some View {
        Button(action: onPresentPendingReflection) {
            HStack(spacing: 8) {
                Image(systemName: "square.and.pencil")
                    .font(.caption.weight(.medium))
                Text("记下《\(book.title)》刚才的想法")
                    .font(.system(size: 13, weight: .regular))
                    .lineLimit(1)
                Image(systemName: "arrow.right")
                    .font(.caption2.weight(.medium))
            }
            .foregroundStyle(ElsepageColor.accent)
            .padding(.horizontal, 16)
            .frame(minHeight: ElsepageSpacing.touchTarget)
            .background(ElsepageColor.accentSoft, in: Capsule())
            .overlay {
                Capsule().stroke(ElsepageColor.accent.opacity(0.24), lineWidth: ElsepageBorder.hairline)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("补写《\(book.title)》的读后想法")
    }

    // MARK: - Drag Evaluation & Haptics

    private func updateDragHover(at point: CGPoint) {
        guard var drag = activeDrag else { return }
        drag.currentLocation = point

        let hitRow = rowFrames.first(where: { $0.value.contains(point) })?.key
            ?? nearestRow(to: point.y)
        let previousHovered = drag.hoveredRow
        drag.hoveredRow = hitRow

        if let hitRow {
            let totalRows = model.bookcaseLayout.rows.count
            if hitRow == drag.sourceRow || hitRow == totalRows {
                drag.hoveredFits = true
                if previousHovered != hitRow, hitRow == totalRows {
                    UISelectionFeedbackGenerator().selectionChanged()
                }
                lastRejectedRow = nil
            } else {
                let fits = model.bookcaseLayout.canFit(
                    drag.book,
                    inRow: hitRow,
                    booksByID: model.booksByID,
                    usableRowWidth: usableRowWidth
                )
                drag.hoveredFits = fits
                if fits {
                    if previousHovered != hitRow {
                        UISelectionFeedbackGenerator().selectionChanged()
                    }
                    lastRejectedRow = nil
                } else if lastRejectedRow != hitRow {
                    // Gentle physical warning haptic when hovering a tier that cannot fit this book.
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    lastRejectedRow = hitRow
                }
            }
        } else {
            drag.hoveredFits = true
            lastRejectedRow = nil
        }

        activeDrag = drag
    }

    private func finishDrag() {
        edgeScrollTask?.cancel()
        edgeScrollTask = nil
        guard let drag = activeDrag else { return }

        if let targetRow = drag.hoveredRow, targetRow != drag.sourceRow {
            let result = model.moveBook(drag.book.id, toRow: targetRow, usableWidth: usableRowWidth)
            switch result {
            case .moved:
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            case .insufficientSpace:
                if lastRejectedRow != targetRow {
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                }
            case .unchanged:
                break
            }
        }

        withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84)) {
            activeDrag = nil
            lastRejectedRow = nil
        }
    }

    private func nearestRow(to y: CGFloat) -> Int? {
        rowFrames.min(by: { abs($0.value.midY - y) < abs($1.value.midY - y) })?.key
    }

    private func updateEdgeAutoScroll(point: CGPoint?, proxy: ScrollViewProxy, totalRows: Int) {
        edgeScrollTask?.cancel()
        edgeScrollTask = nil
        guard let point, activeDrag != nil, totalRows > 0 else { return }

        let topThreshold: CGFloat = 110
        let bottomThreshold: CGFloat = viewportSize.height - 140
        let direction: Int
        if point.y < topThreshold {
            direction = -1
        } else if point.y > bottomThreshold {
            direction = 1
        } else {
            lastAutoScrolledRow = nil
            return
        }

        let currentRow = activeDrag?.hoveredRow ?? (direction > 0 ? totalRows : 0)
        let nextRow = max(0, min(totalRows, currentRow + direction))
        guard nextRow != lastAutoScrolledRow else { return }

        edgeScrollTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled, activeDrag != nil else { return }
            lastAutoScrolledRow = nextRow
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) {
                proxy.scrollTo(Self.rowAnchorID(nextRow), anchor: direction > 0 ? .bottom : .top)
            }
        }
    }

    // MARK: - Initial Scroll & Highlight Locate

    private func performInitialScrollIfNeeded(proxy: ScrollViewProxy) {
        guard !hasPerformedInitialScroll, !model.bookcaseLayout.rows.isEmpty else { return }
        hasPerformedInitialScroll = true

        if let highlight = model.highlightedBook {
            handleHighlightChange(highlight, proxy: proxy)
            return
        }

        if let lastRead = model.lastReadBook,
           let row = model.rowIndex(for: lastRead.id),
           row > 0 {
            DispatchQueue.main.async {
                proxy.scrollTo(Self.rowAnchorID(row), anchor: .center)
            }
        }
    }

    private func handleHighlightChange(_ highlight: ShelfHighlight?, proxy: ScrollViewProxy) {
        highlightDismissTask?.cancel()
        highlightDismissTask = nil
        guard let highlight else { return }

        if let row = model.rowIndex(for: highlight.bookID) {
            DispatchQueue.main.async {
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.46)) {
                    proxy.scrollTo(Self.rowAnchorID(row), anchor: .center)
                }
            }
            if let title = model.booksByID[highlight.bookID]?.title {
                UIAccessibility.post(
                    notification: .announcement,
                    argument: "已定位到第 \(row + 1) 层的《\(title)》"
                )
            }
        }

        let token = highlight.token
        highlightDismissTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4.5))
            guard !Task.isCancelled, model.highlightedBook?.token == token else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.35)) {
                model.clearHighlight()
            }
        }
    }

    private func resolvedSpineColor(for book: Book) -> UIColor {
        if let sampled = model.spineColor(for: book) {
            return sampled
        }
        let seed = ElsepageBookCoverMetrics.seed(for: book.id.rawValue)
        return ElsepageBookCoverMetrics.uiColors(seed: seed).0
    }
}
