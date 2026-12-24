import Foundation

/// Ordered snap detents for the v0.5 non-modal reflection drawer
/// (PRD §7 F5.2 / §21.16).
public enum ReflectionDrawerDetent: Int, CaseIterable, Equatable, Hashable, Sendable, Comparable {
    /// Slim dock bar while continuing to read.
    case collapsed = 0
    /// Default resting height after stopping voice (~35% height, or ~35% reader visible with keyboard).
    case compact35 = 1
    case half55 = 2
    case expanded75 = 3
    /// Leaves ~10% of the reader visible for a quick glance.
    case peek90 = 4
    /// Covers the entire container (0% reader visible).
    case full100 = 5

    public static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// Fraction of the usable container height covered by the drawer when no
    /// keyboard is on screen. `.collapsed` uses `collapsedHeight` instead.
    public var heightFraction: Double {
        switch self {
        case .collapsed: 0
        case .compact35: 0.35
        case .half55: 0.55
        case .expanded75: 0.75
        case .peek90: 0.90
        case .full100: 1.00
        }
    }

    public var accessibilityName: String {
        switch self {
        case .collapsed: "已收起"
        case .compact35: "三分之一屏"
        case .half55: "半屏"
        case .expanded75: "四分之三屏"
        case .peek90: "留出少量原文"
        case .full100: "全屏编辑"
        }
    }
}

/// Pure geometry and snapping math for the multi-detent reflection drawer.
/// All values are expressed in points inside the usable container (safe area excluded
/// at the top; keyboard height measured from the container's bottom edge).
public struct ReflectionDrawerLayout: Equatable, Sendable {
    public let containerHeight: Double
    public let keyboardHeight: Double
    public let collapsedHeight: Double
    public let minKeyboardPanelHeight: Double
    public let tickHysteresis: Double

    public init(
        containerHeight: Double,
        keyboardHeight: Double = 0,
        collapsedHeight: Double = 84,
        minKeyboardPanelHeight: Double = 156,
        tickHysteresis: Double = 6
    ) {
        self.containerHeight = max(1, containerHeight)
        self.keyboardHeight = max(0, min(keyboardHeight, containerHeight))
        self.collapsedHeight = max(48, min(collapsedHeight, containerHeight))
        self.minKeyboardPanelHeight = max(120, minKeyboardPanelHeight)
        self.tickHysteresis = max(0, tickHysteresis)
    }

    public var isKeyboardVisible: Bool {
        keyboardHeight > 40
    }

    /// Vertical space available strictly above the keyboard.
    public var spaceAboveKeyboard: Double {
        max(0, containerHeight - keyboardHeight)
    }

    /// Allowed detents for the current keyboard state.
    /// With the keyboard visible, the default resting detent leaves ~35% (30–40%)
    /// of the container for the reader above the drawer, and users can still pull
    /// up to 10% (`.peek90`) or 0% (`.full100`).
    public var allowedDetents: [ReflectionDrawerDetent] {
        if isKeyboardVisible {
            return [.compact35, .peek90, .full100]
        }
        return ReflectionDrawerDetent.allCases
    }

    /// Panel height strictly above the keyboard for a given detent.
    public func panelHeight(for detent: ReflectionDrawerDetent) -> Double {
        guard isKeyboardVisible else {
            if detent == .collapsed {
                return collapsedHeight
            }
            return min(containerHeight, max(collapsedHeight, containerHeight * detent.heightFraction))
        }

        let available = spaceAboveKeyboard
        let clampedMin = min(available, minKeyboardPanelHeight)
        let readerTarget: Double
        switch detent {
        case .collapsed, .compact35, .half55, .expanded75:
            // Leaves ~35% of the screen height visible for the reader when feasible.
            readerTarget = containerHeight * 0.35
        case .peek90:
            // Leaves 10% of the screen height visible above the drawer.
            readerTarget = containerHeight * 0.10
        case .full100:
            // Covers 100% of the reader area (0% visible).
            readerTarget = 0
        }
        let proposed = available - readerTarget
        return min(available, max(clampedMin, proposed))
    }

    /// Reader height remaining uncovered above the drawer and keyboard.
    public func visibleReaderHeight(for detent: ReflectionDrawerDetent) -> Double {
        max(0, spaceAboveKeyboard - panelHeight(for: detent))
    }

    /// Maps an arbitrary detent into the closest active detent when keyboard state changes.
    public func normalizedDetent(for current: ReflectionDrawerDetent) -> ReflectionDrawerDetent {
        guard isKeyboardVisible else { return current }
        switch current {
        case .peek90: return .peek90
        case .full100: return .full100
        case .collapsed, .compact35, .half55, .expanded75:
            return .compact35
        }
    }

    /// Minimum and maximum draggable heights for the active detent set.
    public var dragBounds: ClosedRange<Double> {
        let detents = allowedDetents
        let minHeight = detents.map { panelHeight(for: $0) }.min() ?? collapsedHeight
        let maxHeight = detents.map { panelHeight(for: $0) }.max() ?? containerHeight
        return min(minHeight, maxHeight)...max(minHeight, maxHeight)
    }

    /// Resolves the resting detent after a drag ends. A fast flick may advance at
    /// most one detent in the swipe direction so the drawer feels crisp and mechanical.
    public func snappedDetent(
        currentHeight: Double,
        startDetent: ReflectionDrawerDetent,
        predictedEndHeight: Double
    ) -> ReflectionDrawerDetent {
        let detents = allowedDetents
        let nearestCurrent = closestDetent(to: currentHeight, in: detents)
        let nearestPredicted = closestDetent(to: predictedEndHeight, in: detents)

        guard let startIndex = detents.firstIndex(of: startDetent),
              let predictedIndex = detents.firstIndex(of: nearestPredicted) else {
            return nearestCurrent
        }

        if predictedIndex > startIndex {
            return detents[min(detents.count - 1, max(detents.firstIndex(of: nearestCurrent) ?? startIndex, startIndex + 1))]
        }
        if predictedIndex < startIndex {
            return detents[max(0, min(detents.firstIndex(of: nearestCurrent) ?? startIndex, startIndex - 1))]
        }
        return nearestCurrent
    }

    /// Detects when a downward drag or flick should dismiss the drawer completely
    /// off-screen (`hidden`), silently saving any non-empty draft on the caller side.
    public func shouldDismiss(
        currentHeight: Double,
        startDetent: ReflectionDrawerDetent,
        predictedEndHeight: Double
    ) -> Bool {
        guard !isKeyboardVisible else { return false }
        if currentHeight < collapsedHeight * 0.5 { return true }
        if startDetent == .collapsed && (currentHeight < collapsedHeight * 0.72 || predictedEndHeight < collapsedHeight * 0.65) {
            return true
        }
        return predictedEndHeight < 0
    }

    /// Detects when a live drag crosses a detent threshold, suitable for firing a
    /// mechanical haptic tick ("滴答"). Uses hysteresis to prevent chatter.
    public func crossedTickDetent(
        forHeight height: Double,
        lastTickDetent: ReflectionDrawerDetent
    ) -> ReflectionDrawerDetent? {
        let detents = allowedDetents
        let candidate = closestDetent(to: height, in: detents)
        guard candidate != lastTickDetent else { return nil }

        let lastHeight = panelHeight(for: lastTickDetent)
        let candidateHeight = panelHeight(for: candidate)
        let midpoint = (lastHeight + candidateHeight) / 2
        if candidateHeight > lastHeight {
            return height >= midpoint + tickHysteresis ? candidate : nil
        } else {
            return height <= midpoint - tickHysteresis ? candidate : nil
        }
    }

    private func closestDetent(to height: Double, in detents: [ReflectionDrawerDetent]) -> ReflectionDrawerDetent {
        detents.min { lhs, rhs in
            abs(panelHeight(for: lhs) - height) < abs(panelHeight(for: rhs) - height)
        } ?? .compact35
    }
}
