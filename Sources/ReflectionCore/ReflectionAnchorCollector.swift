import Foundation
import ReaderCore

/// A single visited reading position recorded while a reflection is active.
public struct ReflectionAnchorRecord: Equatable, Hashable, Sendable {
    public let locator: BookLocator
    public let dwellDuration: TimeInterval
    public let isFromHighlight: Bool
    public let firstSeenOrder: Int

    public init(
        locator: BookLocator,
        dwellDuration: TimeInterval,
        isFromHighlight: Bool = false,
        firstSeenOrder: Int
    ) {
        self.locator = locator
        self.dwellDuration = max(0, dwellDuration)
        self.isFromHighlight = isFromHighlight
        self.firstSeenOrder = firstSeenOrder
    }
}

/// Finalized anchor set for one Reflection: one primary anchor plus up to
/// `maxVisitedCount` dwell-filtered secondary anchors.
public struct ReflectionAnchorSnapshot: Equatable, Sendable {
    public let primary: BookLocator
    public let visited: [BookLocator]

    public init(primary: BookLocator, visited: [BookLocator]) {
        self.primary = primary
        self.visited = visited
    }

    public var allLocators: [BookLocator] {
        [primary] + visited
    }

    /// True when the reader paused at or highlighted additional positions
    /// beyond the primary anchor (e.g. looking back across pages).
    public var isMultiAnchor: Bool {
        !visited.isEmpty
    }
}

/// In-memory anchor collector active *only* while a user-initiated reflection
/// is open (ReadLoop PRD v0.5 F3 / §21.16). Ordinary reading never uses this.
///
/// Rapid page flips pass straight through: a visited location only sticks if
/// the reader dwells for at least `dwellThreshold` seconds or creates a
/// highlight there. Nearby positions in the same resource merge and accumulate
/// dwell time, and the secondary list is capped at `maxVisitedCount`.
public struct ReflectionAnchorCollector: Sendable {
    public let dwellThreshold: TimeInterval
    public let mergeProgressionDelta: Double
    public let maxVisitedCount: Int

    public private(set) var primary: BookLocator
    public private(set) var isPrimaryExactSelection: Bool
    private var visitedRecords: [ReflectionAnchorRecord] = []
    private var pendingLocator: BookLocator
    private var pendingEnteredAt: Date
    private var nextOrder = 0

    public init(
        primary: BookLocator,
        startedAt: Date = Date(),
        isExactSelection: Bool = false,
        dwellThreshold: TimeInterval = 2.5,
        mergeProgressionDelta: Double = 0.015,
        maxVisitedCount: Int = 4
    ) {
        self.primary = primary
        self.isPrimaryExactSelection = isExactSelection
        self.dwellThreshold = max(0, dwellThreshold)
        self.mergeProgressionDelta = max(0, mergeProgressionDelta)
        self.maxVisitedCount = max(0, maxVisitedCount)
        self.pendingLocator = primary
        self.pendingEnteredAt = startedAt
    }

    /// Records a navigation/scroll update from the reader while reflection is active.
    public mutating func recordNavigation(to locator: BookLocator, at now: Date = Date()) {
        settlePending(at: now)
        pendingLocator = locator
        pendingEnteredAt = now
    }

    /// Records a highlight made during reflection. Highlights reflect explicit
    /// intent and are kept immediately without waiting for dwell time.
    public mutating func recordHighlight(locator: BookLocator, at now: Date = Date()) {
        settlePending(at: now)
        if !isPrimaryExactSelection, isNear(locator, primary) {
            primary = locator
            isPrimaryExactSelection = true
        } else {
            insertOrMerge(locator: locator, dwell: 0, isFromHighlight: true)
        }
        pendingLocator = locator
        pendingEnteredAt = now
    }

    /// Non-mutating snapshot for live UI display inside the drawer.
    public func currentSnapshot(at now: Date = Date()) -> ReflectionAnchorSnapshot {
        var copy = self
        return copy.finalize(at: now)
    }

    /// Flushes pending dwell time and returns the ranked, capped anchor snapshot.
    public mutating func finalize(at now: Date = Date()) -> ReflectionAnchorSnapshot {
        settlePending(at: now)
        pendingEnteredAt = now
        let ranked = visitedRecords
            .sorted { lhs, rhs in
                if lhs.isFromHighlight != rhs.isFromHighlight {
                    return lhs.isFromHighlight && !rhs.isFromHighlight
                }
                if lhs.dwellDuration != rhs.dwellDuration {
                    return lhs.dwellDuration > rhs.dwellDuration
                }
                return lhs.firstSeenOrder < rhs.firstSeenOrder
            }
            .prefix(maxVisitedCount)
            .map(\.locator)
        return ReflectionAnchorSnapshot(primary: primary, visited: Array(ranked))
    }

    private mutating func settlePending(at now: Date) {
        let dwell = now.timeIntervalSince(pendingEnteredAt)
        guard dwell >= dwellThreshold else { return }
        if isNear(pendingLocator, primary) {
            return
        }
        insertOrMerge(locator: pendingLocator, dwell: dwell, isFromHighlight: false)
    }

    private mutating func insertOrMerge(locator: BookLocator, dwell: TimeInterval, isFromHighlight: Bool) {
        if let index = visitedRecords.firstIndex(where: { isNear($0.locator, locator) }) {
            let existing = visitedRecords[index]
            let preferredLocator = (isFromHighlight && !existing.isFromHighlight) ? locator : existing.locator
            visitedRecords[index] = ReflectionAnchorRecord(
                locator: preferredLocator,
                dwellDuration: existing.dwellDuration + dwell,
                isFromHighlight: existing.isFromHighlight || isFromHighlight,
                firstSeenOrder: existing.firstSeenOrder
            )
            return
        }
        visitedRecords.append(ReflectionAnchorRecord(
            locator: locator,
            dwellDuration: dwell,
            isFromHighlight: isFromHighlight,
            firstSeenOrder: nextOrder
        ))
        nextOrder += 1
    }

    private func isNear(_ lhs: BookLocator, _ rhs: BookLocator) -> Bool {
        if lhs.identifiesSameAnchor(as: rhs) { return true }
        guard Self.resourceKey(for: lhs.href) == Self.resourceKey(for: rhs.href) else {
            return false
        }
        if let lp = lhs.progression, let rp = rhs.progression {
            return abs(lp - rp) < mergeProgressionDelta
        }
        if let lt = lhs.totalProgression, let rt = rhs.totalProgression {
            return abs(lt - rt) < mergeProgressionDelta
        }
        return false
    }

    private static func resourceKey(for href: String) -> String {
        href.split(separator: "#", maxSplits: 1).first.map(String.init) ?? href
    }
}
