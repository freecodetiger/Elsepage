import AgentRuntime
import AppInfrastructure
import Foundation
import LibraryCore
import Observation
import ReaderCore
import ReaderAgent
import ReadingSessionCore
import ReflectionCore
import RetrievalCore
import UIKit

@MainActor @Observable
final class LibraryModel {
    private let booksRepository: any BookRepository
    let readingRepository: any ReadingRepository
    let reflectionRepository: any ReflectionRepository
    let sessionRepository: any ReadingSessionRepository
    let sessionService: ReadingSessionService
    let files: BookFileStore
    private let audioStore: AudioFileStore
    private let importer: BookImporter
    private let metadataReader: ReadiumMetadataReader
    private let readium: ReadiumServices
    private let indexCoordinator: BookIndexCoordinator
    private let bookIndex: any BookIndexRepository
    let readerAgent: ReaderAgent
    let readerHelpService: ReaderHelpService
    let textAnnotations: any TextAnnotationRepository
    let makePolishService: (@MainActor () async -> TranscriptPolishService?)?

    private(set) var books: [Book] = []
    private(set) var bookcaseLayout: BookcaseLayout = BookcaseLayout()
    private(set) var spineAppearances: [BookID: BookSpineAppearance] = [:]
    private(set) var readingProgress: [BookID: Double] = [:]
    /// Card statistics (阅读时长 / 划线 / 想法), loaded once per reload in a
    /// single grouped query — never re-queried while search filters the library.
    private(set) var bookStats: [BookID: BookLibraryStats] = [:]
    private(set) var covers: [BookID: UIImage] = [:]
    @ObservationIgnored private var spineColors: [BookID: UIColor] = [:]
    @ObservationIgnored private let layoutStore = BookcaseLayoutStore()
    @ObservationIgnored private let appearanceStore = BookSpineAppearanceStore()
    @ObservationIgnored private var lastKnownUsableRowWidth: Double = 342
    /// Current chapter title per book, resolved lazily from the persisted
    /// index. Presentation data like covers: absent until asked for.
    private(set) var chapterTitles: [BookID: String] = [:]
    private(set) var isImporting = false
    private(set) var deletingBookID: BookID?
    var errorMessage: String?
    var duplicateTitle: String?
    var searchQuery = ""
    /// Active arrow indicator target (newly imported book or search-located book).
    var highlightedBook: ShelfHighlight?
    /// Book waiting for the removal confirmation alert.
    var pendingDeletion: Book?
    /// Legacy bindings kept inert so AppShell compiles cleanly without delete-zone drag coupling.
    var isDraggingBook = false
    var trashZoneFrame: CGRect = .zero

    init(
        books: any BookRepository,
        reading: any ReadingRepository,
        sessions: any ReadingSessionRepository,
        reflections: any ReflectionRepository,
        readerAgent: ReaderAgent,
        readerHelpService: ReaderHelpService,
        textAnnotations: any TextAnnotationRepository,
        makePolishService: (@MainActor () async -> TranscriptPolishService?)? = nil,
        files: BookFileStore,
        metadataReader: ReadiumMetadataReader,
        readium: ReadiumServices,
        indexCoordinator: BookIndexCoordinator,
        bookIndex: any BookIndexRepository,
        audioStore: AudioFileStore = .live()
    ) {
        booksRepository = books; readingRepository = reading; self.files = files
        self.audioStore = audioStore
        reflectionRepository = reflections
        sessionRepository = sessions
        sessionService = ReadingSessionService(repository: sessions)
        self.readerAgent = readerAgent
        self.readerHelpService = readerHelpService
        self.textAnnotations = textAnnotations
        self.makePolishService = makePolishService
        importer = BookImporter(repository: books, files: files)
        self.metadataReader = metadataReader
        self.readium = readium
        self.indexCoordinator = indexCoordinator
        self.bookIndex = bookIndex
        if let saved = layoutStore.load() {
            bookcaseLayout = saved
        }
        spineAppearances = appearanceStore.load()
    }

    func reload() async {
        do {
            books = try await booksRepository.allBooks()
            try files.reconcilePendingDeletions(existingBookIDs: books.map(\.id))
            let positions = try await readingRepository.positions(for: books.map(\.id))
            readingProgress = positions.reduce(into: [:]) { result, entry in
                result[entry.key] = entry.value.locator.totalProgression ?? 0
            }
        }
        catch { errorMessage = error.localizedDescription }
        // Card statistics are optional presentation data (like covers): a
        // failed stats load keeps the previous values instead of failing the
        // whole reload.
        if let stats = try? await booksRepository.libraryStats(for: books.map(\.id)) {
            bookStats = stats
        }
        reconcileBookcaseLayout(usableWidth: lastKnownUsableRowWidth)
    }

    /// Imports an EPUB through the full pipeline (staging, metadata, dedupe,
    /// indexing). Returns the book that is now in the library — the freshly
    /// imported one, or the duplicate already stored (with `duplicateTitle`
    /// set); nil when the import failed (`errorMessage` set). Onboarding reuses
    /// this to confirm the first import by title.
    @discardableResult
    func importBook(_ url: URL) async -> Book? {
        isImporting = true; defer { isImporting = false }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let stagedURL = try stageCoordinatedCopy(of: url)
            defer { try? FileManager.default.removeItem(at: stagedURL.deletingLastPathComponent()) }
            let metadata = try await metadataReader.metadata(at: stagedURL)
            switch try await importer.importEPUB(at: stagedURL, metadata: metadata) {
            case .imported(let book):
                await reload()
                highlightedBook = ShelfHighlight(bookID: book.id, reason: .newlyImported)
                indexCoordinator.enqueue(book)
                // 导入完成 (PRD §10.4) — only for a genuinely new book, never for
                // the duplicate path.
                Haptics.importCompleted()
                return book
            case .duplicate(let book):
                duplicateTitle = book.title
                return book
            }
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func resumeBookIndexing() async { await indexCoordinator.resume(books) }

    func readerModel(for book: Book, locator: BookLocator? = nil) -> ReaderModel {
        ReaderModel(
            book: book,
            fileURL: files.url(for: book.id),
            repository: readingRepository,
            books: booksRepository,
            sessions: sessionService,
            reflections: reflectionRepository,
            readerAgent: readerAgent,
            readerHelpService: readerHelpService,
            textAnnotations: textAnnotations,
            makePolishService: makePolishService,
            requestedLocator: locator,
            readium: readium
        )
    }

    var currentBook: Book? {
        books.max { lhs, rhs in
            let lhsDate = lhs.lastOpenedAt ?? lhs.importedAt
            let rhsDate = rhs.lastOpenedAt ?? rhs.importedAt
            return lhsDate < rhsDate
        }
    }

    /// Most recently opened book (`lastOpenedAt != nil`), subtly pulled out on its shelf.
    var lastReadBook: Book? {
        books
            .filter { $0.lastOpenedAt != nil }
            .max { ($0.lastOpenedAt ?? .distantPast) < ($1.lastOpenedAt ?? .distantPast) }
    }

    var booksByID: [BookID: Book] {
        Dictionary(uniqueKeysWithValues: books.map { ($0.id, $0) })
    }

    /// Matching books for the search overlay, ordered by their physical bookcase order.
    var visibleBooks: [Book] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let ordered = orderedBooksInBookcase
        guard !query.isEmpty else { return ordered }
        return ordered.filter { book in
            book.title.localizedCaseInsensitiveContains(query)
                || (book.author?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    private var orderedBooksInBookcase: [Book] {
        let lookup = booksByID
        var result: [Book] = []
        var seen = Set<BookID>()
        for row in bookcaseLayout.rows {
            for id in row {
                if let book = lookup[id], !seen.contains(id) {
                    seen.insert(id)
                    result.append(book)
                }
            }
        }
        for book in books where !seen.contains(book.id) {
            result.append(book)
        }
        return result
    }

    func reconcileBookcaseLayout(usableWidth: Double) {
        let sanitized = max(200, usableWidth)
        lastKnownUsableRowWidth = sanitized
        var updated = bookcaseLayout
        let changed = updated.reconcile(
            with: books,
            usableRowWidth: sanitized,
            appearances: spineAppearances
        )
        if changed || updated != bookcaseLayout {
            bookcaseLayout = updated
            layoutStore.save(updated)
        }
    }

    @discardableResult
    func moveBook(_ bookID: BookID, toRow targetRow: Int, usableWidth: Double) -> BookcaseMoveResult {
        let sanitized = max(200, usableWidth)
        lastKnownUsableRowWidth = sanitized
        var updated = bookcaseLayout
        let result = updated.move(
            bookID,
            toRow: targetRow,
            booksByID: booksByID,
            usableRowWidth: sanitized,
            appearances: spineAppearances
        )
        if case .moved = result {
            bookcaseLayout = updated
            layoutStore.save(updated)
        }
        return result
    }

    func rowIndex(for bookID: BookID) -> Int? {
        bookcaseLayout.rowIndex(of: bookID)
    }

    func locateBook(_ bookID: BookID, reason: ShelfHighlight.Reason = .searchLocated) {
        highlightedBook = ShelfHighlight(bookID: bookID, reason: reason)
    }

    func clearHighlight() {
        highlightedBook = nil
    }

    func appearance(for bookID: BookID) -> BookSpineAppearance {
        spineAppearances[bookID] ?? .default
    }

    func setAppearance(_ appearance: BookSpineAppearance, for bookID: BookID) {
        if appearance.isDefault {
            spineAppearances.removeValue(forKey: bookID)
        } else {
            spineAppearances[bookID] = appearance
        }
        appearanceStore.save(spineAppearances)
    }

    func progress(for book: Book) -> Double? {
        readingProgress[book.id]
    }

    #if DEBUG
    /// QA fixture, opt-in with `-seed-library`: imports the bundled sample
    /// EPUBs so the grid has enough books to exercise drag-swap. Skips when
    /// the shelf already has books, so it never duplicates on relaunch.
    func importDebugBooksIfNeeded() async {
        guard books.count < 3 else { return }
        for index in 1...5 {
            guard let url = Bundle.main.url(forResource: "debug-book-\(index)", withExtension: "epub") else { continue }
            _ = await importBook(url)
        }
    }
    #endif

    /// Quiet per-card metadata line ("读过 24 分钟 · 划线 3 · 想法 2"), or nil
    /// when nothing has accumulated yet so fresh books stay uncluttered.
    func statsLine(for book: Book) -> String? {
        bookStats[book.id]?.metadataDescription
    }

    func cover(for book: Book) -> UIImage? {
        covers[book.id]
    }

    func spineColor(for book: Book) -> UIColor? {
        spineColors[book.id]
    }

    func loadCover(for book: Book) async {
        guard covers[book.id] == nil else { return }
        do {
            if let cover = try await metadataReader.cover(at: files.url(for: book.id), fitting: .init(width: 480, height: 720)) {
                spineColors[book.id] = Self.sampleSpineColor(from: cover)
                covers[book.id] = cover
            }
        } catch is CancellationError {
            return
        } catch {
            // A cover is optional presentation data. Reading/import remains
            // usable when an EPUB omits one or exposes an unreadable image.
        }
    }

    /// Sample a small sRGB thumbnail once per imported cover. Prefer ink colors
    /// over pale paper, then limit brightness so the small spine title stays legible.
    private static func sampleSpineColor(from cover: UIImage) -> UIColor? {
        guard let image = cover.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let side = 12
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let didDraw = pixels.withUnsafeMutableBytes { bytes in
            guard let bitmap = CGContext(
                data: bytes.baseAddress,
                width: side,
                height: side,
                bitsPerComponent: 8,
                bytesPerRow: side * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ) else { return false }
            bitmap.interpolationQuality = .medium
            bitmap.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard didDraw else { return nil }

        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var total: CGFloat = 0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = CGFloat(pixels[index + 3])
            guard alpha >= 32 else { continue }
            let r = CGFloat(pixels[index]) / alpha
            let g = CGFloat(pixels[index + 1]) / alpha
            let b = CGFloat(pixels[index + 2]) / alpha
            let chroma = max(r, g, b) - min(r, g, b)
            let weight = alpha * (0.12 + 2 * chroma)
            red += r * weight
            green += g * weight
            blue += b * weight
            total += weight
        }
        guard total > 0 else { return nil }
        let tint = UIColor(red: red / total, green: green / total, blue: blue / total, alpha: 1)
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        guard tint.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil) else { return nil }
        return UIColor(
            hue: hue,
            saturation: min(0.56, saturation),
            brightness: min(0.43, max(0.23, brightness * 0.66)),
            alpha: 1
        )
    }

    /// The chapter the saved position sits in, read from the persisted index —
    /// the shelf never opens the EPUB for this. Books that are not indexed yet
    /// (or have no usable TOC) leave the shelf's chapter line empty.
    func loadChapterTitle(for book: Book) async {
        guard chapterTitles[book.id] == nil else { return }
        do {
            guard let position = try await readingRepository.positions(for: [book.id])[book.id] else { return }
            let chapters = try await bookIndex.chapters(for: book.id, from: position.locator, to: nil)
            chapterTitles[book.id] = ChapterTitle.readingChapter(in: chapters.map(\.title))
        } catch {
            // Optional presentation data; a missing chapter must not surface an
            // error over the shelf. Same policy as `loadCover`.
        }
    }

    func delete(_ book: Book) async {
        guard deletingBookID == nil else { return }
        deletingBookID = book.id
        defer { deletingBookID = nil }
        do {
            let audioNames = try await reflectionRepository.audioFileNames(for: book.id)
            for audioName in audioNames {
                if let metadata = try? await audioStore.metadata(for: audioName) {
                    try? await AudioWaveformStore.shared.remove(cacheKey: metadata.checksum)
                }
            }
            let stagedAudio = try audioStore.stageDeletion(fileNames: audioNames)
            let trashed: TrashedBookFile?
            do {
                trashed = try files.stageDeletion(bookID: book.id)
            } catch {
                audioStore.restoreDeletion(stagedAudio)
                throw error
            }
            do {
                try await booksRepository.delete(book.id)
            } catch {
                if let trashed {
                    do { try files.restore(trashed, for: book.id) }
                    catch { errorMessage = "无法恢复 EPUB 文件：\(error.localizedDescription)" }
                }
                audioStore.restoreDeletion(stagedAudio)
                throw error
            }
            files.commitDeletion(trashed)
            audioStore.commitDeletion(stagedAudio)
            readium.invalidate(files.url(for: book.id))
            books.removeAll { $0.id == book.id }
            var updatedLayout = bookcaseLayout
            if updatedLayout.remove(book.id) {
                bookcaseLayout = updatedLayout
                layoutStore.save(updatedLayout)
            }
            if highlightedBook?.bookID == book.id {
                highlightedBook = nil
            }
            if spineAppearances.removeValue(forKey: book.id) != nil {
                appearanceStore.save(spineAppearances)
            }
            readingProgress[book.id] = nil
            bookStats[book.id] = nil
            covers[book.id] = nil
            spineColors[book.id] = nil
            chapterTitles[book.id] = nil
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func stageCoordinatedCopy(of url: URL) throws -> URL {
        var coordinationError: NSError?
        var result: Result<URL, Error>!
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { coordinated in
            do {
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let staged = directory.appendingPathComponent(coordinated.lastPathComponent)
                try FileManager.default.copyItem(at: coordinated, to: staged)
                result = .success(staged)
            } catch { result = .failure(error) }
        }
        if let coordinationError { throw coordinationError }
        return try result.get()
    }
}

struct ShelfHighlight: Equatable {
    enum Reason: Equatable {
        case newlyImported
        case searchLocated
    }

    let bookID: BookID
    let reason: Reason
    let token: UUID = UUID()
}
