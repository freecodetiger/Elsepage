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
    /// Becomes true after the initial `reload()` completes so the library never flashes
    /// an empty-state placeholder over the mahogany backdrop during cold startup.
    private(set) var hasLoaded = false
    private(set) var bookcaseLayout: BookcaseLayout = BookcaseLayout()
    private(set) var spineAppearances: [BookID: BookSpineAppearance] = [:]
    /// Cover-derived heritage color swatch per book (`@Observable` tracked & persisted
    /// so the 3D bookcase displays each book's real cover-matched swatch on frame 1).
    private(set) var coverColorPresets: [BookID: BookSpineColorPreset] = [:]
    private(set) var readingProgress: [BookID: Double] = [:]
    /// Card statistics (阅读时长 / 划线 / 想法), loaded once per reload in a
    /// single grouped query — never re-queried while search filters the library.
    private(set) var bookStats: [BookID: BookLibraryStats] = [:]
    private(set) var covers: [BookID: UIImage] = [:]
    @ObservationIgnored private let layoutStore = BookcaseLayoutStore()
    @ObservationIgnored private let appearanceStore = BookSpineAppearanceStore()
    @ObservationIgnored private let coverColorStore = BookCoverColorCacheStore()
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
        coverColorPresets = coverColorStore.load()
    }

    func reloadIfNeeded() async {
        guard !hasLoaded else {
            Perf.shared.event("library.reload.skip")
            return
        }
        await reload()
    }

    func reload() async {
        let interval = Perf.shared.begin(.tabReloadLibrary)
        Perf.shared.event("library.reload.begin")
        defer {
            Perf.shared.end(interval)
            Perf.shared.event("library.reload.end")
        }
        do {
            let freshBooks = try await booksRepository.allBooks()
            if books != freshBooks {
                books = freshBooks
            }
            try files.reconcilePendingDeletions(existingBookIDs: freshBooks.map(\.id))
            let positions = try await readingRepository.positions(for: freshBooks.map(\.id))
            let freshProgress = positions.reduce(into: [BookID: Double]()) { result, entry in
                result[entry.key] = entry.value.locator.totalProgression ?? 0
            }
            if readingProgress != freshProgress {
                readingProgress = freshProgress
            }
        }
        catch { errorMessage = error.localizedDescription }
        hasLoaded = true
        // Card statistics are optional presentation data (like covers): a
        // failed stats load keeps the previous values instead of failing the
        // whole reload.
        if let stats = try? await booksRepository.libraryStats(for: books.map(\.id)),
           bookStats != stats {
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

    /// Only the selected book requests a print texture. The thumbnail dictionary
    /// stays small and the RealityKit cache owns the decoded GPU result.
    func pickupArtwork(for book: Book) async -> UIImage? {
        guard !Task.isCancelled, booksByID[book.id] != nil else { return nil }
        let artwork = try? await metadataReader.cover(
            at: files.url(for: book.id),
            fitting: CGSize(width: 2048, height: 2048)
        )
        guard !Task.isCancelled, booksByID[book.id] != nil else { return nil }
        return artwork
    }

    /// Returns the concrete heritage swatch automatically chosen for `book`
    /// (classified from its real EPUB cover when available, or deterministic fallback).
    func automaticColorPreset(for book: Book) -> BookSpineColorPreset {
        coverColorPresets[book.id] ?? BookSpineColorClassifier.fallbackPreset(for: book.id)
    }

    /// True once `book`'s real EPUB cover artwork has been classified into a heritage swatch.
    func hasCoverDerivedColor(for book: Book) -> Bool {
        coverColorPresets[book.id] != nil
    }

    func spineColor(for book: Book) -> UIColor? {
        guard let preset = coverColorPresets[book.id] else { return nil }
        let rgb = BookSpineSwatchSpec.spec(for: preset).base
        return UIColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1)
    }

    private var loadingCoverIDs: Set<BookID> = []

    func loadCover(for book: Book) async {
        guard covers[book.id] == nil, !loadingCoverIDs.contains(book.id) else { return }
        loadingCoverIDs.insert(book.id)
        defer { loadingCoverIDs.remove(book.id) }
        do {
            if let cover = try await metadataReader.cover(at: files.url(for: book.id), fitting: .init(width: 480, height: 720)) {
                if let classified = Self.classifyCoverColor(from: cover),
                   coverColorPresets[book.id] != classified {
                    coverColorPresets[book.id] = classified
                    coverColorStore.save(coverColorPresets)
                }
                covers[book.id] = cover
            }
        } catch is CancellationError {
            return
        } catch {
            // A cover is optional presentation data. Reading/import remains
            // usable when an EPUB omits one or exposes an unreadable image.
        }
    }

    /// Samples a `24×36` sRGB thumbnail of the real EPUB cover and maps its dominant
    /// visual subject color into our 12-swatch curated heritage palette.
    private static func classifyCoverColor(from cover: UIImage) -> BookSpineColorPreset? {
        guard let image = cover.cgImage, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let width = 24
        let height = 36
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let didDraw = pixels.withUnsafeMutableBytes { bytes in
            guard let bitmap = CGContext(
                data: bytes.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ) else { return false }
            bitmap.interpolationQuality = .medium
            bitmap.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard didDraw else { return nil }
        return BookSpineColorClassifier.classifyRGBA(pixels: pixels, width: width, height: height)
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
            if coverColorPresets.removeValue(forKey: book.id) != nil {
                coverColorStore.save(coverColorPresets)
            }
            readingProgress[book.id] = nil
            bookStats[book.id] = nil
            covers[book.id] = nil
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
