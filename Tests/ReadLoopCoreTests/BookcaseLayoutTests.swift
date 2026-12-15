import Foundation
import LibraryCore
import Testing

@Suite("BookcaseLayout & BookSpineMetrics")
struct BookcaseLayoutTests {

    private func makeBook(
        title: String = "测试书",
        fileSize: Int64 = 1_000_000,
        importedAt: Date = Date(timeIntervalSince1970: 1_700_000_000),
        uuidByte1: UInt8 = 128,
        uuidByte2: UInt8 = 2
    ) -> Book {
        let uuid = UUID(uuid: (
            UInt8.random(in: 0...255), uuidByte1, uuidByte2, UInt8.random(in: 0...255),
            UInt8.random(in: 0...255), UInt8.random(in: 0...255), UInt8.random(in: 0...255), UInt8.random(in: 0...255),
            UInt8.random(in: 0...255), UInt8.random(in: 0...255), UInt8.random(in: 0...255), UInt8.random(in: 0...255),
            UInt8.random(in: 0...255), UInt8.random(in: 0...255), UInt8.random(in: 0...255), UInt8.random(in: 0...255)
        ))
        return Book(
            id: BookID(rawValue: uuid),
            fingerprint: ContentFingerprint(rawValue: uuid.uuidString),
            title: title,
            author: "作者",
            fileName: "\(uuid.uuidString).epub",
            fileSize: fileSize,
            importedAt: importedAt
        )
    }

    @Test("Spine metrics stay within physical bounds and remain deterministic")
    func spineMetricsBoundsAndDeterminism() {
        let thin = makeBook(fileSize: 50_000, uuidByte1: 0, uuidByte2: 0)
        let medium = makeBook(fileSize: 2_000_000, uuidByte1: 128, uuidByte2: 2)
        let thick = makeBook(fileSize: 40_000_000, uuidByte1: 255, uuidByte2: 4)

        let wThin = BookSpineMetrics.width(for: thin)
        let wMedium = BookSpineMetrics.width(for: medium)
        let wThick = BookSpineMetrics.width(for: thick)

        #expect(wThin >= BookSpineMetrics.minWidth && wThin <= BookSpineMetrics.maxWidth)
        #expect(wMedium >= BookSpineMetrics.minWidth && wMedium <= BookSpineMetrics.maxWidth)
        #expect(wThick >= BookSpineMetrics.minWidth && wThick <= BookSpineMetrics.maxWidth)
        #expect(wThin < wMedium)
        #expect(wMedium < wThick)

        // Determinism across repeated calls.
        #expect(BookSpineMetrics.width(for: medium) == wMedium)
        #expect(BookSpineMetrics.heights.contains(BookSpineMetrics.height(for: thin)))
        #expect(BookSpineMetrics.heights.contains(BookSpineMetrics.height(for: thick)))
    }

    @Test("CJK titles render upright vertical; pure Latin titles rotate clockwise")
    func spineTextOrientationAndPunctuation() {
        #expect(BookSpineTextOrientation.orientation(for: "缓慢的注视") == .verticalUpright)
        #expect(BookSpineTextOrientation.orientation(for: "iOS 设计原则") == .verticalUpright)
        #expect(BookSpineTextOrientation.orientation(for: "村上春樹の言葉") == .verticalUpright)
        #expect(BookSpineTextOrientation.orientation(for: "Thinking, Fast and Slow") == .rotatedClockwise)
        #expect(BookSpineTextOrientation.orientation(for: "1984") == .rotatedClockwise)

        let vertical = BookSpineTextOrientation.verticalDisplayTitle(for: "《思考》—（修订版）")
        #expect(vertical == "︽思考︾︱︵修订版︶")
    }

    @Test("Initial layout wraps rows strictly by physical book thickness")
    func initialWrappingByThickness() {
        // Each thick book has width ~41pt; gap = 2pt.
        // Usable width = 128pt fits 3 books (41 + 2 + 41 + 2 + 41 = 127), 4th wraps to row 1.
        let books = (0..<5).map { idx in
            makeBook(
                title: "Book \(idx)",
                fileSize: 30_000_000,
                importedAt: Date(timeIntervalSince1970: 1_000 + Double(idx)),
                uuidByte1: 200
            )
        }
        let layout = BookcaseLayout.initial(books: books, usableRowWidth: 128)
        #expect(layout.rows.count == 2)
        #expect(layout.rows[0] == books[0..<3].map(\.id))
        #expect(layout.rows[1] == books[3..<5].map(\.id))
    }

    @Test("New imports always append to bottom-most row rightmost, opening a new row when full")
    func newImportsAppendToBottomRow() {
        let b0 = makeBook(title: "B0", fileSize: 30_000_000, importedAt: Date(timeIntervalSince1970: 1), uuidByte1: 200)
        let b1 = makeBook(title: "B1", fileSize: 30_000_000, importedAt: Date(timeIntervalSince1970: 2), uuidByte1: 200)
        let b2 = makeBook(title: "B2", fileSize: 30_000_000, importedAt: Date(timeIntervalSince1970: 3), uuidByte1: 200)
        let b3 = makeBook(title: "B3", fileSize: 30_000_000, importedAt: Date(timeIntervalSince1970: 4), uuidByte1: 200)

        // Row 0 deliberately has room (only 1 book), row 1 has 1 book, usable width fits 2 books (84pt).
        var layout = BookcaseLayout(rows: [[b0.id], [b1.id]])
        let lookup = Dictionary(uniqueKeysWithValues: [b0, b1, b2, b3].map { ($0.id, $0) })

        // b2 must land at bottom row (row 1) rightmost — NOT filling row 0's deliberate empty space!
        let r2 = layout.appendToBottomRow(b2, booksByID: lookup, usableRowWidth: 86)
        #expect(r2 == 1)
        #expect(layout.rows == [[b0.id], [b1.id, b2.id]])

        // Row 1 is now full (41 + 2 + 41 = 84, adding 41+2 = 127 > 86), so b3 opens row 2.
        let r3 = layout.appendToBottomRow(b3, booksByID: lookup, usableRowWidth: 86)
        #expect(r3 == 2)
        #expect(layout.rows == [[b0.id], [b1.id, b2.id], [b3.id]])
    }

    @Test("Moving a book to another tier appends to rightmost, rejects full tier without mutating, and prunes emptied tier")
    func moveAcrossRowsAndFullRowRejection() {
        let b0 = makeBook(title: "B0", fileSize: 30_000_000, uuidByte1: 200) // ~41pt
        let b1 = makeBook(title: "B1", fileSize: 30_000_000, uuidByte1: 200) // ~41pt
        let b2 = makeBook(title: "B2", fileSize: 30_000_000, uuidByte1: 200) // ~41pt
        let lookup = Dictionary(uniqueKeysWithValues: [b0, b1, b2].map { ($0.id, $0) })

        // Row 0 is full (2 books = 84pt in 86pt width). Row 1 has 1 book.
        var layout = BookcaseLayout(rows: [[b0.id, b1.id], [b2.id]])

        // Trying to move b2 onto full row 0 fails cleanly with `.insufficientSpace` and zero mutation.
        let rejected = layout.move(b2.id, toRow: 0, booksByID: lookup, usableRowWidth: 86)
        if case .insufficientSpace(let targetRow, _, _) = rejected {
            #expect(targetRow == 0)
        } else {
            Issue.record("Expected insufficientSpace, got \(rejected)")
        }
        #expect(layout.rows == [[b0.id, b1.id], [b2.id]])

        // Moving b0 onto row 1 succeeds and places b0 at row 1's rightmost slot.
        let moved = layout.move(b0.id, toRow: 1, booksByID: lookup, usableRowWidth: 86)
        #expect(moved == .moved(fromRow: 0, toRow: 1))
        #expect(layout.rows == [[b1.id], [b2.id, b0.id]])

        // Moving b1 onto a newly created bottom row (index 2) empties row 0 and prunes it.
        let movedToNew = layout.move(b1.id, toRow: 2, booksByID: lookup, usableRowWidth: 86)
        #expect(movedToNew == .moved(fromRow: 0, toRow: 1))
        #expect(layout.rows == [[b2.id, b0.id], [b1.id]])
    }

    @Test("Reconcile removes deleted books, prunes empty rows, preserves manual tiers, and encodes round-trip")
    func reconcileAndCodableRoundTrip() throws {
        let b0 = makeBook(title: "B0", importedAt: Date(timeIntervalSince1970: 1))
        let b1 = makeBook(title: "B1", importedAt: Date(timeIntervalSince1970: 2))
        let b2 = makeBook(title: "B2", importedAt: Date(timeIntervalSince1970: 3))
        let deleted = makeBook(title: "Gone", importedAt: Date(timeIntervalSince1970: 0))

        var layout = BookcaseLayout(rows: [[deleted.id], [b1.id, b0.id]])
        let changed = layout.reconcile(with: [b0, b1, b2], usableRowWidth: 342)
        #expect(changed)
        // Row with deleted book pruned; manual order [b1, b0] preserved; b2 appended at bottom rightmost.
        #expect(layout.rows == [[b1.id, b0.id, b2.id]])

        let data = try JSONEncoder().encode(layout)
        let decoded = try JSONDecoder().decode(BookcaseLayout.self, from: data)
        #expect(decoded == layout)
    }

    @Test("Custom BookSpineAppearance shape overrides physical width/height and serializes cleanly")
    func customSpineAppearanceOverridesAndRoundTrip() throws {
        let book = makeBook(title: "定制藏书", fileSize: 1_500_000)
        let pocket = BookSpineAppearance(shape: .pocket, binding: .slimObi, color: .mossSage, font: .wenkai)
        let folio = BookSpineAppearance(shape: .folio, binding: .clothRaisedBands, color: .slateIndigo, font: .songti)

        #expect(BookSpineMetrics.width(for: book, appearance: pocket) == 29.0)
        #expect(BookSpineMetrics.height(for: book, appearance: pocket) == 168.0)
        #expect(BookSpineMetrics.width(for: book, appearance: folio) == 40.5)
        #expect(BookSpineMetrics.height(for: book, appearance: folio) == 196.0)
        #expect(BookSpineAppearance.default.isDefault)
        #expect(!pocket.isDefault)

        let data = try JSONEncoder().encode(pocket)
        let decoded = try JSONDecoder().decode(BookSpineAppearance.self, from: data)
        #expect(decoded == pocket)
    }
}
