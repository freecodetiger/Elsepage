import LibraryCore
import SwiftUI
import UIKit

/// A single selection owns its input. RealityKit samples this on each display frame
/// so small changes of hand position never invalidate the whole bookcase.
@MainActor
final class PickupInput {
    var hitsBook: ((CGPoint) -> Bool)?
    var frame: CGRect = .zero
    var tilt: CGSize = .zero
    var pull: CGFloat = 0
    var opening: Float = 0
    var fraction: Float = 0
    var returning = false
    var onReturned: (() -> Void)?
}

extension EnvironmentValues {
    @Entry var shelfTurning: Bool = false
}

struct FocusedBookOverlay: View {
    @Environment(\.shelfTurning) private var turning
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
        let heightFraction: CGFloat = wide ? 0.70 : (dynamicTypeSize.isAccessibilitySize ? 0.39 : 0.54)
        let width = min(viewportSize.width * (wide ? 0.40 : 0.71), viewportSize.height * heightFraction * aspect)
        let height = width / aspect
        ZStack {
            LinearGradient(colors: [.black.opacity(0.08), .black.opacity(0.30)],
                           startPoint: .top, endPoint: .bottom)
                .opacity(Double(focusProgress))
                .ignoresSafeArea()
            Color.clear
                .frame(width: width, height: height)
                .offset(y: wide ? -16 : -40)
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .named("shelfStage")).offsetBy(dx: origin.x, dy: origin.y)
                } action: { input.frame = $0 }
                .allowsHitTesting(false)
            Text(progress > 0 ? "已读 " + progress.formatted(.percent.precision(.fractionLength(0))) : "未读")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.white.opacity(0.88))
                .shadow(radius: 3)
                .offset(y: min(viewportSize.height / 2 - 30, height * 0.80 + (wide ? 0 : -16)))
                .opacity(presented && !turning ? 1 : 0)
                .animation(.easeOut(duration: 0.16), value: turning)
                .allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture(coordinateSpace: .named("shelfStage")) { point in
            let screen = CGPoint(x: point.x + origin.x, y: point.y + origin.y)
            if input.hitsBook?(screen) ?? input.frame.contains(screen) {
                if input.returning { catchBook() }
                else if presented { openBook() }
            } else { dismissAnimated() }
        }
        .gesture(manipulation)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(bookAccessibilityLabel)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { openBook() }
        .accessibilityAction(named: "放回书架") { dismissAnimated() }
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
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 160 : 680))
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

    private func openBook() {
        guard !input.returning else { return }
        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.46)
        onOpenReader()
    }

    private func catchBook() {
        input.returning = false
        isDismissing = false
        withAnimation(.easeOut(duration: 0.2)) {
            focusProgress = 1
            presented = true
        }
    }

    private var manipulation: some Gesture {
        DragGesture(minimumDistance: 7)
            .updating($dragging) { _, active, _ in active = true }
            .onChanged { value in
                if input.returning { catchBook() }
                let dx = value.translation.width
                let dy = value.translation.height
                let down = max(0, dy - abs(dx) * 0.8)
                input.pull = min(1, down / 160)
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
