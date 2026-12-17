import LibraryCore
import SwiftUI
import UIKit

/// A single selection owns its input. RealityKit samples this on each display frame
/// so small changes of hand position never invalidate the whole bookcase.
@MainActor
final class PickupInput {
    var frame: CGRect = .zero
    var tilt: CGSize = .zero
    var pull: CGFloat = 0
    var returning = false
    var onReturned: (() -> Void)?
}

struct FocusedBookOverlay: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let book: Book
    let input: PickupInput
    let returnAfterReading: Bool
    let progress: Double
    let aspect: CGFloat
    let viewportSize: CGSize
    let safeInsets: EdgeInsets
    let namespace: Namespace.ID
    let hasPendingReflection: Bool
    @Binding var focusProgress: CGFloat

    let onOpenReader: () -> Void
    let onPresentReflection: () -> Void
    let onRequestCustomize: () -> Void
    let onRequestMoveSheet: () -> Void
    let onRequestDelete: () -> Void

    @State private var presented = false
    @State private var isDismissing = false
    @GestureState private var dragging = false
    @AccessibilityFocusState private var coverAccessibilityFocused: Bool

    var body: some View {
        let origin = CGPoint(x: safeInsets.leading, y: safeInsets.top)
        let wide = viewportSize.width > viewportSize.height
        let layout = wide ? AnyLayout(HStackLayout(spacing: 28)) : AnyLayout(VStackLayout(spacing: 22))
        let heightFraction: CGFloat = wide ? 0.70 : (dynamicTypeSize.isAccessibilitySize ? 0.39 : 0.54)
        let width = min(viewportSize.width * (wide ? 0.40 : 0.71), viewportSize.height * heightFraction * aspect)
        ZStack {
            Color.clear
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { dismissAnimated() }
                .gesture(manipulation)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("放回书架")
                .accessibilityHint("轻点把《\(book.title)》放回书架原位")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { dismissAnimated() }

            layout {
                // The only visible book is the scene entity. This target also defines
                // the projection rectangle and the origin of the native reader zoom.
                bookTarget
                    .frame(width: width, height: width / aspect)
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .named("shelfStage"))
                            .offsetBy(dx: origin.x, dy: origin.y)
                    } action: { frame in
                        input.frame = frame
                    }

                ViewThatFits(in: .vertical) {
                    metadataBlock.fixedSize(horizontal: false, vertical: true)
                    ScrollView { metadataBlock.frame(maxWidth: .infinity) }
                        .scrollBounceBehavior(.basedOnSize)
                }
                .padding(.vertical, 14)
                .padding(.horizontal, 18)
                .frame(maxWidth: wide ? min(350, viewportSize.width * 0.42) : min(380, viewportSize.width - 48))
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .opacity(presented ? 1 : 0)
                .allowsHitTesting(presented)
                .accessibilityHidden(!presented)
            }
            .padding(.top, 54)
            .padding(.bottom, 20)
        }
        .disabled(isDismissing)
        .accessibilityAction(.escape) { dismissAnimated() }
        .onAppear {
            guard !input.returning else { return }
            if focusProgress == 0 { Haptics.bookPulled() }
            withAnimation(.easeOut(duration: reduceMotion ? 0.16 : 0.32)) {
                focusProgress = 1
            }
        }
        .task {
            guard !presented, !input.returning else { return }
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 160 : 580))
            guard !Task.isCancelled, !input.returning else { return }
            withAnimation(.easeOut(duration: reduceMotion ? 0.1 : 0.25)) { presented = true }
            coverAccessibilityFocused = true
        }
        .onChange(of: returnAfterReading, initial: true) { _, shouldReturn in
            if shouldReturn { dismissAnimated() }
        }
        .onChange(of: dragging) { _, active in
            if !active { releaseGrip() }
        }
    }

    private var bookTarget: some View {
        Color.clear
            .contentShape(Rectangle())
            .modifier(ZoomSource(id: book.id, namespace: namespace, cornerRadius: 4))
            .onTapGesture {
                guard !isDismissing else { return }
                if presented { onOpenReader() } else { dismissAnimated() }
            }
            .gesture(manipulation)
            .accessibilityElement(children: .ignore)
            .accessibilityFocused($coverAccessibilityFocused)
            .accessibilityLabel(bookAccessibilityLabel)
            .accessibilityHint("轻点打开阅读，或向下滑动放回书架")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onOpenReader() }
            .accessibilityAction(named: "放回书架") { dismissAnimated() }
            .accessibilityAction(named: "自定义书脊外观") { onRequestCustomize() }
            .accessibilityAction(named: "移至其他书架层") { onRequestMoveSheet() }
            .accessibilityAction(named: "从书架移除") { onRequestDelete() }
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

    private var metadataBlock: some View {
        VStack(spacing: 0) {
            Button {
                guard !isDismissing else { return }
                onOpenReader()
            } label: {
                VStack(spacing: 6) {
                    Text(book.title)
                        .font(ElsepageFont.studySectionTitle)
                        .tracking(0.4)
                        .lineSpacing(5)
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

    private var manipulation: some Gesture {
        DragGesture(minimumDistance: 7)
            .updating($dragging) { _, active, _ in active = true }
            .onChanged { value in
                guard !isDismissing else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                let down = max(0, dy - abs(dx) * 0.8)
                input.pull = min(1, down / 160)
                if !reduceMotion {
                    input.tilt = CGSize(
                        width: max(-1, min(1, dx / 110)),
                        height: max(-1, min(1, dy / 80))
                    )
                }
            }
            .onEnded { value in
                let movement = value.translation
                if movement.height > abs(movement.width) * 1.25,
                   movement.height >= 98 || (movement.height >= 36 && value.predictedEndTranslation.height >= 170) {
                    dismissAnimated()
                } else {
                    releaseGrip()
                }
            }
    }

    private func releaseGrip() {
        guard !isDismissing else { return }
        input.tilt = .zero
        input.pull = 0
    }

    private func dismissAnimated() {
        guard !input.returning else { return }
        input.returning = true
        isDismissing = true
        Perf.shared.startFrameBurst(label: "shelf.focus.dismiss", key: .shelfFocusDismissFrame, duration: 1.0)
        withAnimation(.easeOut(duration: reduceMotion ? 0.12 : 0.20)) { presented = false }
        // Keep the app bar non-interactive until the entity has actually landed.
        withAnimation(.easeOut(duration: reduceMotion ? 0.18 : 0.80)) { focusProgress = 0.10 }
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
