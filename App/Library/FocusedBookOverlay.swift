import LibraryCore
import SwiftUI
import UIKit

/// Foreground optical-focus stage shown when a book is pulled out of its wooden
/// bookcase slot. Drives `focusProgress` in `[0, 1]` so the bookcase behind it
/// blurs, recedes, and fades top/bottom chrome in continuous physical lockstep.
struct FocusedBookOverlay: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let book: Book
    let coverImage: UIImage?
    let progress: Double
    let sourceFrame: CGRect
    let viewportSize: CGSize
    let topSafeAreaInset: CGFloat
    let namespace: Namespace.ID
    let hasPendingReflection: Bool
    @Binding var focusProgress: CGFloat

    let onOpenReader: () -> Void
    let onDismissComplete: () -> Void
    let onPresentReflection: () -> Void
    let onRequestCustomize: () -> Void
    let onRequestMoveSheet: () -> Void
    let onRequestDelete: () -> Void

    @State private var presented = false
    @State private var dragOffsetY: CGFloat = 0
    @State private var isDismissing = false
    @AccessibilityFocusState private var coverAccessibilityFocused: Bool

    private var isDark: Bool { colorScheme == .dark }
    private var seed: Int { ElsepageBookCoverMetrics.seed(for: book.id.rawValue) }

    private var coverWidth: CGFloat {
        let base: CGFloat = dynamicTypeSize.isAccessibilitySize ? 168 : 216
        return min(base, max(150, viewportSize.width - 116))
    }

    private var coverHeight: CGFloat {
        coverWidth / ElsepageBookCoverMetrics.aspectRatio
    }

    private var cornerRadius: CGFloat {
        min(5, coverWidth * 0.024)
    }

    /// Distance from viewport center to the shelf slot center so the book extracts
    /// along a continuous physical path from its exact bookcase position.
    private var extractionStartOffset: CGSize {
        guard sourceFrame.width > 0, sourceFrame.height > 0 else {
            return CGSize(width: 0, height: 32)
        }
        let localMidY = sourceFrame.midY - topSafeAreaInset
        let targetCenterY = viewportSize.height * 0.44
        return CGSize(
            width: sourceFrame.midX - viewportSize.width / 2,
            height: localMidY - targetCenterY
        )
    }

    private var dismissRatio: CGFloat {
        min(1, max(0, dragOffsetY / 160))
    }

    var body: some View {
        let activeScale: CGFloat = presented
            ? (1.0 - 0.14 * dismissRatio)
            : (reduceMotion ? 0.95 : 0.34)
        let activeOffsetX: CGFloat = presented ? 0 : (reduceMotion ? 0 : extractionStartOffset.width)
        let activeOffsetY: CGFloat = presented
            ? (dragOffsetY * 0.72)
            : (reduceMotion ? 0 : extractionStartOffset.height)
        let turnDegrees: Double = presented ? 0 : (reduceMotion ? 0 : -44)
        let tiltDegrees: Double = reduceMotion ? 0 : Double(dismissRatio * 8)

        ZStack {
            // Optical depth-of-field scrim + tap-to-return-to-shelf backdrop
            ShelfWoodPalette.focusScrim(dark: isDark)
                .opacity(Double(focusProgress))
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {
                    dismissAnimated()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("放回书架")
                .accessibilityHint("轻点把《\(book.title)》放回书架原位")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { dismissAnimated() }

            // Focused book + clean CJK metadata card
            VStack(spacing: 0) {
                Spacer(minLength: 32)

                focusedCover
                    .scaleEffect(activeScale)
                    .rotation3DEffect(
                        .degrees(turnDegrees),
                        axis: (x: 0, y: 1, z: 0),
                        perspective: 0.45
                    )
                    .rotation3DEffect(
                        .degrees(tiltDegrees),
                        axis: (x: 1, y: 0, z: 0),
                        perspective: 0.45
                    )
                    .offset(x: activeOffsetX, y: activeOffsetY)
                    .opacity(presented ? 1 : (reduceMotion ? 0 : 0.85))
                    .accessibilityFocused($coverAccessibilityFocused)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(bookAccessibilityLabel)
                    .accessibilityHint("轻点打开阅读，或向下滑动放回书架")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(named: "打开阅读") { onOpenReader() }
                    .accessibilityAction(named: "放回书架") { dismissAnimated() }
                    .accessibilityAction(named: "自定义书脊外观") { onRequestCustomize() }
                    .accessibilityAction(named: "移至其他书架层") { onRequestMoveSheet() }
                    .accessibilityAction(named: "从书架移除") { onRequestDelete() }

                metadataBlock
                    .padding(.top, 22)
                    .padding(.horizontal, 28)
                    .opacity(presented ? Double(max(0, 1 - dismissRatio * 1.4)) : 0)
                    .offset(y: (presented ? 0 : 12) + dragOffsetY * 0.45)

                Spacer(minLength: 48)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .gesture(pullDownToReturnGesture)

            // Quiet top-right floating circular glass menu for per-book spine customization & shelf placement
            VStack {
                HStack {
                    Spacer(minLength: 0)
                    Menu {
                        Button {
                            onRequestCustomize()
                        } label: {
                            Label("自定义书脊外观", systemImage: "paintbrush")
                        }
                        Button {
                            onRequestMoveSheet()
                        } label: {
                            Label("移至其他书架层", systemImage: "books.vertical")
                        }
                        Divider()
                        Button(role: .destructive) {
                            onRequestDelete()
                        } label: {
                            Label("从书架移除", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(ElsepageColor.textPrimary)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .elsepageFloatingGlass(Circle())
                    .accessibilityLabel("更多书籍选项")
                }
                .padding(.horizontal, ElsepageSpacing.page)
                .padding(.top, 6)
                Spacer(minLength: 0)
            }
            .opacity(presented ? Double(max(0, 1 - dismissRatio * 1.4)) : 0)
            .allowsHitTesting(presented && !isDismissing)
        }
        .onAppear {
            Haptics.bookPulled()
            let animation: Animation = reduceMotion
                ? .easeOut(duration: 0.22)
                : .spring(response: 0.44, dampingFraction: 0.84)
            withAnimation(animation) {
                presented = true
                focusProgress = 1
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                coverAccessibilityFocused = true
            }
        }
    }

    private var focusedCover: some View {
        let baked = ShelfCoverTextureCache.texture(
            for: book,
            image: coverImage,
            seed: seed,
            width: coverWidth,
            cornerRadius: cornerRadius,
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize
        )

        return ZStack(alignment: .bottom) {
            // Pre-baked ultra-soft floating studio shadow beneath the held book
            Image(uiImage: BookShadowSprites.ambientPool(dark: isDark))
                .resizable()
                .frame(width: coverWidth * 1.38, height: 54)
                .offset(y: 26)
                .opacity(presented ? Double(0.95 - dismissRatio * 0.6) : 0)
                .allowsHitTesting(false)

            Image(uiImage: baked)
                .resizable()
                .interpolation(.high)
                .frame(width: coverWidth, height: coverHeight)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .shadow(
                    color: Color.black.opacity(isDark ? 0.55 : 0.20),
                    radius: 22,
                    x: 0,
                    y: 14
                )
                .modifier(ZoomSource(id: book.id, namespace: namespace, active: presented, cornerRadius: cornerRadius))
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .onTapGesture {
                    guard !isDismissing else { return }
                    onOpenReader()
                }
                .contextMenu {
                    Button {
                        onOpenReader()
                    } label: {
                        Label(progress > 0 ? "继续阅读" : "开始阅读", systemImage: "book.pages")
                    }
                    Button {
                        onRequestCustomize()
                    } label: {
                        Label("自定义书脊外观", systemImage: "paintbrush")
                    }
                    Button {
                        onRequestMoveSheet()
                    } label: {
                        Label("移至其他书架层", systemImage: "books.vertical")
                    }
                    Divider()
                    Button(role: .destructive) {
                        onRequestDelete()
                    } label: {
                        Label("从书架移除", systemImage: "trash")
                    }
                }
        }
    }

    private var metadataBlock: some View {
        VStack(spacing: 0) {
            Button {
                guard !isDismissing else { return }
                onOpenReader()
            } label: {
                VStack(spacing: 6) {
                    Text(book.title)
                        .font(.system(.title3, design: .default, weight: .regular))
                        .lineSpacing(6)
                        .foregroundStyle(ElsepageColor.textPrimary)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)

                    if let author = book.author, !author.isEmpty {
                        Text(author)
                            .font(.system(.subheadline, design: .default, weight: .regular))
                            .foregroundStyle(ElsepageColor.textSecondary)
                            .lineLimit(1)
                    }

                    if progress > 0 {
                        HStack(spacing: 10) {
                            progressRail(progress)
                                .frame(width: 124)
                            Text("\(Int((progress * 100).rounded()))%")
                                .font(.caption.weight(.regular))
                                .monospacedDigit()
                                .foregroundStyle(ElsepageColor.accent)
                        }
                        .padding(.top, 8)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if hasPendingReflection {
                Button(action: onPresentReflection) {
                    HStack(spacing: 6) {
                        Image(systemName: "square.and.pencil")
                            .font(.caption.weight(.medium))
                        Text("记下刚才的想法")
                            .font(.footnote.weight(.medium))
                            .lineLimit(1)
                        Image(systemName: "arrow.right")
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(ElsepageColor.accent)
                    .padding(.horizontal, 16)
                    .frame(minHeight: ElsepageSpacing.touchTarget)
                    .background(ElsepageColor.accentSoft, in: Capsule())
                    .overlay {
                        Capsule()
                            .stroke(ElsepageColor.accent.opacity(0.24), lineWidth: ElsepageBorder.hairline)
                    }
                }
                .buttonStyle(.plain)
                .padding(.top, 16)
                .accessibilityLabel("补写《\(book.title)》的读后想法")
            }
        }
    }

    private func progressRail(_ value: Double) -> some View {
        let clamped = max(0, min(1, value))
        return GeometryReader { proxy in
            Capsule()
                .fill(ElsepageColor.surfaceSecondary)
                .overlay(alignment: .leading) {
                    Capsule()
                        .fill(ElsepageColor.accent)
                        .frame(width: proxy.size.width * clamped)
                }
        }
        .frame(height: 2.5)
        .accessibilityHidden(true)
    }

    private var pullDownToReturnGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                guard !isDismissing else { return }
                let dy = max(0, value.translation.height)
                dragOffsetY = dy
                focusProgress = max(0, 1 - dy / 160)
            }
            .onEnded { value in
                guard !isDismissing else { return }
                let dy = max(0, value.translation.height)
                let predicted = max(0, value.predictedEndTranslation.height)
                if dy >= 84 || predicted >= 140 {
                    dismissAnimated()
                } else {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.84)) {
                        dragOffsetY = 0
                        focusProgress = 1
                    }
                }
            }
    }

    private func dismissAnimated() {
        guard !isDismissing else { return }
        isDismissing = true
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        let animation: Animation = reduceMotion
            ? .easeOut(duration: 0.18)
            : .spring(response: 0.34, dampingFraction: 0.88)
        withAnimation(animation) {
            presented = false
            dragOffsetY = 0
            focusProgress = 0
        }
        let delay: Double = reduceMotion ? 0.18 : 0.28
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            onDismissComplete()
        }
    }

    private var bookAccessibilityLabel: String {
        var parts: [String] = [book.title]
        if let author = book.author, !author.isEmpty {
            parts.append(author)
        }
        if progress > 0 {
            parts.append("已读 \(Int((progress * 100).rounded()))%")
        } else {
            parts.append("未开始阅读")
        }
        return parts.joined(separator: "，")
    }
}
