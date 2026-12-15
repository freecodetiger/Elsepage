import Foundation

/// Reading direction for book spine typography.
/// CJK titles render as upright vertical glyphs (never rotated 90° sideways);
/// pure Latin/numeric titles follow hardcover clockwise 90° spine convention.
public enum BookSpineTextOrientation: Equatable, Sendable {
    case verticalUpright
    case rotatedClockwise

    public static func orientation(for title: String) -> BookSpineTextOrientation {
        for scalar in title.unicodeScalars {
            if isEastAsianScalar(scalar) {
                return .verticalUpright
            }
        }
        return .rotatedClockwise
    }

    /// Maps horizontal East-Asian punctuation to upright vertical presentation forms.
    public static func verticalDisplayTitle(for title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var result = ""
        result.reserveCapacity(trimmed.count)
        for char in trimmed {
            switch char {
            case "《": result.append("︽")
            case "》": result.append("︾")
            case "（", "(": result.append("︵")
            case "）", ")": result.append("︶")
            case "「": result.append("﹁")
            case "」": result.append("﹂")
            case "『": result.append("﹃")
            case "』": result.append("﹄")
            case "【", "[": result.append("︻")
            case "】", "]": result.append("︼")
            case "—", "–", "-": result.append("︱")
            case "…": result.append("⋮")
            case "：", ":": result.append("︰")
            case "、": result.append("︑")
            case "，": result.append("︐")
            default: result.append(char)
            }
        }
        return result
    }

    private static func isEastAsianScalar(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x4E00...0x9FFF, // CJK Unified Ideographs
             0x3400...0x4DBF, // CJK Extension A
             0x3040...0x309F, // Hiragana
             0x30A0...0x30FF, // Katakana
             0xAC00...0xD7AF, // Hangul Syllables
             0xF900...0xFAFF: // CJK Compatibility Ideographs
            return true
        default:
            return false
        }
    }
}

/// Deterministic physical geometry for books resting on the multi-tier wooden bookcase.
/// Derived purely from existing `Book` metadata (`fileSize` and `id`) with zero schema changes.
public enum BookSpineMetrics {
    public static let minWidth: Double = 29
    public static let maxWidth: Double = 41
    public static let bookGap: Double = 2
    public static let heights: [Double] = [168, 175, 182, 189, 196]
    public static let compartmentHeight: Double = 214
    public static let plankThickness: Double = 14
    public static let cabinetOuterMargin: Double = 14
    public static let sideStileWidth: Double = 10
    public static let innerRowPadding: Double = 6
    public static let bookendMinRemainingWidth: Double = 26

    private static let minFileBytes: Double = 150_000
    private static let maxFileBytes: Double = 25_000_000

    /// Inner usable width of a single bookcase tier for a given viewport width.
    public static func usableRowWidth(forViewportWidth viewportWidth: Double) -> Double {
        let chrome = 2 * (cabinetOuterMargin + sideStileWidth + innerRowPadding)
        return max(200, viewportWidth - chrome)
    }

    /// Deterministic spine thickness in `[29, 41]` pt, rounded to `0.5pt`,
    /// honoring any user-customized shape preset.
    public static func width(for book: Book, appearance: BookSpineAppearance? = nil) -> Double {
        if let custom = appearance?.shape.fixedWidth {
            return custom
        }
        let clampedBytes = min(maxFileBytes, max(minFileBytes, Double(max(0, book.fileSize))))
        let normalized = (log(clampedBytes) - log(minFileBytes)) / (log(maxFileBytes) - log(minFileBytes))
        let base = minWidth + normalized * (maxWidth - minWidth)
        // Subtle deterministic ±1.5pt variation so identically sized files stay organic.
        let jitterUnit = Double(book.id.rawValue.uuid.1) / 255.0
        let jitter = (jitterUnit - 0.5) * 3.0
        let raw = min(maxWidth, max(minWidth, base + jitter))
        return (raw * 2.0).rounded() / 2.0
    }

    /// Deterministic trim height from five realistic publication formats (`168...196` pt),
    /// honoring any user-customized shape preset.
    public static func height(for book: Book, appearance: BookSpineAppearance? = nil) -> Double {
        if let custom = appearance?.shape.fixedHeight {
            return custom
        }
        let index = Int(book.id.rawValue.uuid.2) % heights.count
        return heights[index]
    }
}

/// Outcome of attempting to manually move a book onto the right end of another bookcase tier.
public enum BookcaseMoveResult: Equatable, Sendable {
    case moved(fromRow: Int, toRow: Int)
    case unchanged
    case insufficientSpace(targetRow: Int, requiredWidth: Double, remainingWidth: Double)
}

/// Persistent physical arrangement of books across multi-tier wooden bookcase shelves.
/// Each inner array represents one tier from left to right; rows never auto-sort.
public struct BookcaseLayout: Equatable, Codable, Sendable {
    public var rows: [[BookID]]

    public init(rows: [[BookID]] = []) {
        self.rows = rows
    }

    public var isEmpty: Bool {
        rows.allSatisfy(\.isEmpty)
    }

    /// Builds an initial layout by packing books in ascending `importedAt` order across tiers.
    public static func initial(books: [Book], usableRowWidth: Double) -> BookcaseLayout {
        var layout = BookcaseLayout()
        _ = layout.reconcile(with: books, usableRowWidth: usableRowWidth)
        return layout
    }

    public func rowIndex(of bookID: BookID) -> Int? {
        rows.firstIndex { $0.contains(bookID) }
    }

    public func location(of bookID: BookID) -> (row: Int, column: Int)? {
        for (rowIdx, row) in rows.enumerated() {
            if let colIdx = row.firstIndex(of: bookID) {
                return (rowIdx, colIdx)
            }
        }
        return nil
    }

    /// Total horizontal width currently occupied by books (and inter-book gaps) on `rowIndex`.
    public func usedWidth(
        forRow rowIndex: Int,
        booksByID: [BookID: Book],
        appearances: [BookID: BookSpineAppearance] = [:]
    ) -> Double {
        guard rows.indices.contains(rowIndex) else { return 0 }
        let existing = rows[rowIndex].compactMap { booksByID[$0] }
        guard !existing.isEmpty else { return 0 }
        let booksTotal = existing.reduce(0.0) { $0 + BookSpineMetrics.width(for: $1, appearance: appearances[$1.id]) }
        let gapsTotal = Double(max(0, existing.count - 1)) * BookSpineMetrics.bookGap
        return booksTotal + gapsTotal
    }

    /// Remaining horizontal room on `rowIndex` before touching the right stile.
    public func remainingWidth(
        forRow rowIndex: Int,
        booksByID: [BookID: Book],
        usableRowWidth: Double,
        appearances: [BookID: BookSpineAppearance] = [:]
    ) -> Double {
        max(0, usableRowWidth - usedWidth(forRow: rowIndex, booksByID: booksByID, appearances: appearances))
    }

    /// Additional width needed to place `book` at the rightmost end of `rowIndex`.
    public func requiredAdditionalWidth(
        for book: Book,
        inRow rowIndex: Int,
        booksByID: [BookID: Book],
        appearances: [BookID: BookSpineAppearance] = [:]
    ) -> Double {
        let base = BookSpineMetrics.width(for: book, appearance: appearances[book.id])
        guard rows.indices.contains(rowIndex) else { return base }
        let hasExisting = rows[rowIndex].contains { booksByID[$0] != nil }
        return hasExisting ? (base + BookSpineMetrics.bookGap) : base
    }

    /// Returns whether `book` physically fits onto the rightmost end of `rowIndex`.
    public func canFit(
        _ book: Book,
        inRow rowIndex: Int,
        booksByID: [BookID: Book],
        usableRowWidth: Double,
        appearances: [BookID: BookSpineAppearance] = [:]
    ) -> Bool {
        guard rows.indices.contains(rowIndex) else { return true }
        if rows[rowIndex].contains(book.id) { return true }
        let existingCount = rows[rowIndex].reduce(0) { $0 + (booksByID[$1] != nil ? 1 : 0) }
        // Always allow at least one book on an empty tier even on narrow screens.
        if existingCount == 0 { return true }
        let used = usedWidth(forRow: rowIndex, booksByID: booksByID, appearances: appearances)
        let needed = requiredAdditionalWidth(for: book, inRow: rowIndex, booksByID: booksByID, appearances: appearances)
        return used + needed <= usableRowWidth + 0.001
    }

    /// Places a newly imported book at the rightmost end of the bottom-most row,
    /// opening a new bottom row if the current bottom row cannot fit its thickness.
    @discardableResult
    public mutating func appendToBottomRow(
        _ book: Book,
        booksByID: [BookID: Book],
        usableRowWidth: Double,
        appearances: [BookID: BookSpineAppearance] = [:]
    ) -> Int {
        if let existingRow = rowIndex(of: book.id) {
            return existingRow
        }
        var lookup = booksByID
        lookup[book.id] = book

        if let lastIndex = rows.indices.last,
           canFit(book, inRow: lastIndex, booksByID: lookup, usableRowWidth: usableRowWidth, appearances: appearances) {
            rows[lastIndex].append(book.id)
            return lastIndex
        } else {
            rows.append([book.id])
            return rows.count - 1
        }
    }

    /// Reconciles persisted rows against the authoritative library book list:
    /// removes deleted or duplicate entries, prunes empty rows, and appends any
    /// unplaced books (in ascending `importedAt` order) onto the bottom-most row.
    @discardableResult
    public mutating func reconcile(
        with books: [Book],
        usableRowWidth: Double,
        appearances: [BookID: BookSpineAppearance] = [:]
    ) -> Bool {
        let before = rows
        let booksByID = Dictionary(uniqueKeysWithValues: books.map { ($0.id, $0) })

        var seen = Set<BookID>()
        var cleaned: [[BookID]] = []
        for row in rows {
            var kept: [BookID] = []
            for id in row where booksByID[id] != nil && !seen.contains(id) {
                seen.insert(id)
                kept.append(id)
            }
            if !kept.isEmpty {
                cleaned.append(kept)
            }
        }
        rows = cleaned

        let missing = books
            .filter { !seen.contains($0.id) }
            .sorted { lhs, rhs in
                if lhs.importedAt != rhs.importedAt {
                    return lhs.importedAt < rhs.importedAt
                }
                return lhs.id.description < rhs.id.description
            }

        for book in missing {
            appendToBottomRow(book, booksByID: booksByID, usableRowWidth: usableRowWidth, appearances: appearances)
        }

        return rows != before
    }

    /// Moves `bookID` to the rightmost end of `targetRow` (or creates a new bottom
    /// tier when `targetRow == rows.count`). Rejects with `.insufficientSpace`
    /// without mutating any row if the target tier cannot fit the book's thickness.
    @discardableResult
    public mutating func move(
        _ bookID: BookID,
        toRow targetRow: Int,
        booksByID: [BookID: Book],
        usableRowWidth: Double,
        appearances: [BookID: BookSpineAppearance] = [:]
    ) -> BookcaseMoveResult {
        guard let book = booksByID[bookID],
              let sourceRow = rowIndex(of: bookID),
              targetRow >= 0,
              targetRow <= rows.count
        else {
            return .unchanged
        }

        if targetRow == sourceRow {
            return .unchanged
        }

        // Dropping onto the "new bottom tier" zone.
        if targetRow == rows.count {
            if sourceRow == rows.count - 1 && rows[sourceRow].count == 1 {
                return .unchanged
            }
            rows[sourceRow].removeAll { $0 == bookID }
            rows.append([bookID])
            var finalRow = rows.count - 1
            if rows[sourceRow].isEmpty {
                rows.remove(at: sourceRow)
                finalRow -= 1
            }
            return .moved(fromRow: sourceRow, toRow: finalRow)
        }

        // Dropping onto an existing tier's rightmost slot.
        guard canFit(book, inRow: targetRow, booksByID: booksByID, usableRowWidth: usableRowWidth, appearances: appearances) else {
            let required = requiredAdditionalWidth(for: book, inRow: targetRow, booksByID: booksByID, appearances: appearances)
            let remaining = remainingWidth(forRow: targetRow, booksByID: booksByID, usableRowWidth: usableRowWidth, appearances: appearances)
            return .insufficientSpace(targetRow: targetRow, requiredWidth: required, remainingWidth: remaining)
        }

        rows[targetRow].append(bookID)
        rows[sourceRow].removeAll { $0 == bookID }
        var finalRow = targetRow
        if rows[sourceRow].isEmpty {
            rows.remove(at: sourceRow)
            if sourceRow < targetRow {
                finalRow -= 1
            }
        }
        return .moved(fromRow: sourceRow, toRow: finalRow)
    }

    @discardableResult
    public mutating func remove(_ bookID: BookID) -> Bool {
        guard let sourceRow = rowIndex(of: bookID) else { return false }
        rows[sourceRow].removeAll { $0 == bookID }
        if rows[sourceRow].isEmpty {
            rows.remove(at: sourceRow)
        }
        return true
    }
}

/// Pure geometric math for RealityKit 3D bookcase cross-row drag targeting and
/// screen-edge auto-scrolling, shared between UI and unit tests.
public enum BookcaseDragMath {
    /// Maps a 3D world Y coordinate inside the bookcase to the target logical row index.
    /// - Tiers `0..<occupiedRowCount` map directly to existing rows.
    /// - Any visible empty tier below the occupied rows maps to `occupiedRowCount`
    ///   (which `BookcaseLayout.move(_:toRow:)` interprets as "create new bottom tier").
    public static func targetRowIndex(
        worldY: Float,
        topCrownHeight: Float,
        tierStep: Float,
        occupiedRowCount: Int,
        displayedTierCount: Int
    ) -> Int {
        guard occupiedRowCount > 0, tierStep > 0 else { return 0 }
        let rawFloat = (-topCrownHeight - worldY) / tierStep
        let maxVisualTier = max(occupiedRowCount - 1, displayedTierCount - 1)
        let visualTier = min(maxVisualTier, max(0, Int(floor(rawFloat))))
        if visualTier >= occupiedRowCount {
            return occupiedRowCount
        }
        return visualTier
    }

    /// Computes vertical edge auto-scroll velocity in points/second during a 3D book drag.
    /// Negative values scroll upward (toward earlier tiers), positive values scroll downward.
    public static func edgeAutoScrollVelocity(
        touchY: Double,
        viewportHeight: Double,
        edgeZone: Double = 78,
        maxPointsPerSecond: Double = 420
    ) -> Double {
        guard viewportHeight > edgeZone * 2, edgeZone > 0 else { return 0 }
        if touchY < edgeZone {
            let t = max(0, min(1, (edgeZone - touchY) / edgeZone))
            return -maxPointsPerSecond * t * t
        }
        let bottomStart = viewportHeight - edgeZone
        if touchY > bottomStart {
            let t = max(0, min(1, (touchY - bottomStart) / edgeZone))
            return maxPointsPerSecond * t * t
        }
        return 0
    }
}
