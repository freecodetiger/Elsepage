import LibraryCore
import SwiftUI

struct LibraryShelfRow: View {
    static let slotWidth: CGFloat = 44
    static let coverGap: CGFloat = 4

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding private var focusedID: BookID?
    @Binding private var isMoving: Bool
    @State private var scrollPosition: ScrollPosition
    @State private var scrollOffset: CGFloat

    let books: [Book]
    private let orderedBookIDs: [BookID]
    let focusIndex: Int
    let width: CGFloat
    let coverWidth: CGFloat
    let model: LibraryModel
    let namespace: Namespace.ID
    let zoomEnabled: Bool
    let hideFocusedCover: Bool
    let open: (Book) -> Void
    let accessibilityLabel: (Book) -> String

    init(
        books: [Book],
        focusIndex: Int,
        focusedID: Binding<BookID?>,
        isMoving: Binding<Bool>,
        width: CGFloat,
        coverWidth: CGFloat,
        model: LibraryModel,
        namespace: Namespace.ID,
        zoomEnabled: Bool,
        hideFocusedCover: Bool,
        open: @escaping (Book) -> Void,
        accessibilityLabel: @escaping (Book) -> String
    ) {
        self.books = books
        orderedBookIDs = books.map(\.id)
        self.focusIndex = focusIndex
        _focusedID = focusedID
        _isMoving = isMoving
        self.width = width
        self.coverWidth = coverWidth
        self.model = model
        self.namespace = namespace
        self.zoomEnabled = zoomEnabled
        self.hideFocusedCover = hideFocusedCover
        self.open = open
        self.accessibilityLabel = accessibilityLabel
        let offset = CGFloat(focusIndex) * Self.stride(for: coverWidth)
        _scrollPosition = State(initialValue: ScrollPosition(x: offset))
        _scrollOffset = State(initialValue: offset)
    }

    private static func stride(for coverWidth: CGFloat) -> CGFloat {
        max(slotWidth, (coverWidth + slotWidth) / 2 + coverGap)
    }

    private var scrollStride: CGFloat { Self.stride(for: coverWidth) }
    private var endOffset: CGFloat { CGFloat(books.count - 1) * scrollStride }
    private var bookHeight: CGFloat { coverWidth / ElsepageBookCoverMetrics.aspectRatio }
    private var shadowClearance: CGFloat { LibraryShelfBook.shadowClearance }
    private var spread: CGFloat { scrollStride - Self.slotWidth }

    var body: some View {
        ScrollView(.horizontal) {
            // A uniform track lets the native scroll view handle drag and bounce.
            // Pins widen around its center without changing the scrollable width.
            Color.clear
                .frame(width: width + endOffset, height: bookHeight + shadowClearance)
                .contentShape(Rectangle())
                .overlay(alignment: .leading) {
                    stage
                        .offset(x: min(endOffset, max(0, scrollOffset)))
                }
        }
        .frame(width: width, height: bookHeight + shadowClearance)
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .scrollTargetBehavior(ShelfSnap(stride: scrollStride, endOffset: endOffset))
        .scrollPosition($scrollPosition)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.x + geometry.contentInsets.leading
        } action: { _, offset in
            scrollOffset = offset
        }
        .onScrollPhaseChange { previous, phase, context in
            switch phase {
            case .idle:
                if isMoving {
                    finishScroll(
                        at: context.geometry.contentOffset.x + context.geometry.contentInsets.leading,
                        interrupted: previous == .tracking
                    )
                }
            case .tracking:
                // A finger on a still cover can tap it. A finger that stops
                // deceleration must wait until the row settles again.
                break
            default:
                isMoving = true
            }
        }
        .onChange(of: orderedBookIDs) {
            align(to: focusIndex)
        }
        .onChange(of: scrollStride) {
            align(to: focusIndex)
        }
        .onAppear { align(to: focusIndex) }
        .onDisappear { isMoving = false }
        .environment(\.layoutDirection, .leftToRight)
    }

    private var stage: some View {
        let center = min(endOffset, max(0, scrollOffset)) / scrollStride
        let radius = Int(ceil(width / (2 * Self.slotWidth))) + 1
        let start = max(0, Int(center.rounded(.down)) - radius)
        let end = min(books.count - 1, Int(center.rounded(.up)) + radius)
        let visible = (start...end).map { (index: $0, book: books[$0]) }

        return ZStack(alignment: .bottom) {
            ForEach(visible, id: \.book.id) { entry in
                let distance = CGFloat(entry.index) - center
                let x = distance * Self.slotWidth + spread * spreadFraction(at: distance)
                let faceDistance = reduceMotion ? CGFloat(entry.index - focusIndex) : distance
                let turnProgress = min(1, abs(faceDistance) / 0.8)
                // Turn early enough to keep the cover clear of the next spine.
                let turn = 87 * turnProgress * (2 - turnProgress)

                bookButton(
                    entry.book,
                    index: entry.index,
                    facesLeft: faceDistance < 0,
                    turn: Double(turn),
                    width: coverWidth * (1 - 0.18 * min(1, abs(faceDistance)))
                )
                .offset(x: x)
                .zIndex(-Double(abs(distance)))
                .accessibilityHidden(abs(x) > width / 2)
            }
        }
        .frame(width: width, height: bookHeight, alignment: .bottom)
        .padding(.bottom, shadowClearance)
    }

    private func spreadFraction(at distance: CGFloat) -> CGFloat {
        let magnitude = abs(distance)
        if magnitude <= 0.75 { return distance }
        let progress = min(1, (magnitude - 0.75) / 0.25)
        // Keep the center under the finger. Ease into the denser side spacing
        // so a spine's speed changes smoothly as it crosses into that area.
        let eased = progress + progress * progress * (1 - progress)
        return (distance < 0 ? -1 : 1) * (0.75 + 0.25 * eased)
    }

    private func bookButton(_ book: Book, index: Int, facesLeft: Bool, turn: Double, width: CGFloat) -> some View {
        let isFocused = index == focusIndex

        return Button {
            guard !isMoving else { return }
            if isFocused {
                open(book)
            } else {
                select(index)
            }
        } label: {
            LibraryShelfBook(
                book: book,
                image: model.cover(for: book),
                bindingColor: model.spineColor(for: book),
                namespace: namespace,
                zoomActive: isFocused && zoomEnabled && !isMoving,
                facesLeft: facesLeft,
                coverWidth: width,
                turn: turn
            )
            .opacity(isFocused && hideFocusedCover ? 0 : 1)
            .frame(width: isFocused ? coverWidth : Self.slotWidth)
            .frame(minHeight: 44, alignment: .bottom)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(role: .destructive) { model.pendingDeletion = book } label: {
                Label("从书架移除", systemImage: "trash")
            }
        }
        .accessibilityIdentifier(isFocused ? "library.shelf.center" : "library.shelf.spine")
        .accessibilityLabel(accessibilityLabel(book))
        .accessibilityHint(isFocused ? Text("打开并继续阅读") : Text("将这本书移到中央"))
        .accessibilitySortPriority(isFocused ? 1 : 0)
        .accessibilityAction(named: "移除这本书") { model.pendingDeletion = book }
        .task(id: book.id) { await model.loadCover(for: book) }
    }

    private func select(_ index: Int) {
        let offset = CGFloat(index) * scrollStride
        if reduceMotion {
            align(to: index)
            focusedID = books[index].id
        } else {
            withAnimation(.smooth(duration: 0.30)) {
                scrollPosition.scrollTo(x: offset)
            }
        }
    }

    private func finishScroll(at offset: CGFloat, interrupted: Bool) {
        scrollOffset = offset
        let index = Int((min(endOffset, max(0, offset)) / scrollStride).rounded())
        let target = CGFloat(index) * scrollStride
        if interrupted, abs(offset - target) > 1 {
            // Holding a finger down during deceleration can stop between books.
            select(index)
            if !reduceMotion { return }
        }
        focusedID = books[index].id
        isMoving = false
    }

    private func align(to index: Int) {
        let offset = CGFloat(index) * scrollStride
        scrollOffset = offset
        scrollPosition.scrollTo(x: offset)
        isMoving = false
    }
}

private struct ShelfSnap: ScrollTargetBehavior {
    let stride: CGFloat
    let endOffset: CGFloat

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        // Quantize the system's predicted resting position before deceleration.
        let snapped = (target.rect.minX / stride).rounded() * stride
        target.rect.origin.x = min(endOffset, max(0, snapped))
        target.anchor = .topLeading
    }
}
