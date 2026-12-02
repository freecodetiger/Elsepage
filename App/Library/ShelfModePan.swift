import SwiftUI
import UIKit

enum ShelfModeMotion {
    static let travel: CGFloat = 128

    static func progress(distance: CGFloat) -> CGFloat {
        min(1, max(0, distance / travel))
    }

    static func commits(distance: CGFloat, velocity: CGFloat) -> Bool {
        let momentum = min(56, max(-56, velocity * 0.12))
        return distance >= 14 && distance + momentum >= 54
    }
}

/// Resolve the axis before either nested scroll view claims an eligible pan.
struct ShelfModePan: UIGestureRecognizerRepresentable {
    let expanded: Bool
    let canStart: Bool
    let begin: () -> Void
    let change: (CGFloat) -> Void
    let end: (CGFloat, CGFloat) -> Void
    let cancel: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.maximumNumberOfTouches = 1
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.parent = self
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let direction: CGFloat = expanded ? 1 : -1
        let distance = direction * recognizer.translation(in: nil).y
        switch recognizer.state {
        case .began:
            begin()
            change(distance)
        case .changed:
            change(distance)
        case .ended:
            end(distance, direction * recognizer.velocity(in: nil).y)
        case .cancelled:
            cancel()
        default:
            break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: ShelfModePan

        init(parent: ShelfModePan) {
            self.parent = parent
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            // An expanded grid only opts in if the touch itself starts at the top.
            parent.canStart
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard parent.canStart, let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: nil)
            let direction: CGFloat = parent.expanded ? 1 : -1
            return direction * velocity.y > abs(velocity.x) * 1.15
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            (otherGestureRecognizer.view as? UIScrollView)?.panGestureRecognizer === otherGestureRecognizer
        }
    }
}
