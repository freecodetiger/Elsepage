import AgentRuntime
import AppInfrastructure
import CoreGraphics
import Foundation
import LibraryCore
import Observation
import ReaderCore
import ReaderAgent
import ReadingSessionCore
import ReflectionCore
import SpeechCore
import UIKit

/// A live text selection captured from the navigator, plus its on-screen
/// frame in navigator (full-screen) coordinates. The selection toolbar is
/// visible exactly while a context is set.
struct ReaderSelectionContext: Equatable {
    let locator: BookLocator
    let range: AnnotationRange?
    let text: String
    let frame: CGRect?
}

struct ReaderHelpPresentation: Identifiable {
    let id = UUID()
    let model: ReaderHelpModel
}

struct ReaderBookThoughtItem: Identifiable, Equatable {
    let reflection: Reflection
    let primaryLocator: BookLocator?
    let visitedLocators: [BookLocator]
    var id: ReflectionID { reflection.id }
}

enum ReaderReflectionMode: Equatable {
    case hidden
    /// Ambient voice-first state: no drawer, no top glass chrome, hit-test pass-through.
    case listening
    /// Non-modal 6-detent drawer for reviewing transcript, editing, or chatting with 页外.
    case drawer
}

/// The single in-place annotation surface. Either the toolbar for a fresh
/// selection or the menu of an existing highlight — never both at once.
struct ReaderAnnotationConflict: Equatable {
    let noteID: UUID
    let highlightID: UUID
    let anchor: CGRect?
}

enum ReaderAnnotationMenu: Equatable {
    case selection(ReaderSelectionContext)
    case highlight(id: UUID, anchor: CGRect?)
    case conflict(ReaderAnnotationConflict)
}

enum ReaderNoteEditorTarget: Hashable {
    case highlight(UUID)
    case note(UUID)
}

/// One note-editor presentation. Carries a fresh id per request so the
/// item-based sheet always re-presents, even for the same note opened twice
/// in a row.
struct ReaderNoteEditorRequest: Identifiable, Equatable {
    let id = UUID()
    let target: ReaderNoteEditorTarget
}

/// Short-lived, non-blocking feedback pill. The delete kinds carry the exact
/// state needed to undo, so nothing is lost while the pill is visible.
struct ReaderTransientNotice: Equatable, Identifiable {
    enum Kind: Equatable {
        case copied
        case highlightOverlap
        case deletedHighlight(TextAnnotation)
        case deletedNote(TextAnnotation)
        /// 从 Agent Citation 跳回原文 (PRD §10.3) — chrome-level acknowledgment
        /// only; the EPUB content itself never animates (P1).
        case returnedToSource
    }

    let id = UUID()
    let kind: Kind
}

@MainActor @Observable
final class ReaderModel {
    let book: Book
    let fileURL: URL
    let repository: any ReadingRepository
    private let books: any BookRepository
    let reflectionRepository: any ReflectionRepository
    let readerAgent: ReaderAgent
    let readerHelpService: ReaderHelpService
    let textAnnotationRepository: any TextAnnotationRepository
    let makePolishService: (@MainActor () async -> TranscriptPolishService?)?
    /// Injected by ReaderScreen so reflection models built here can report
    /// achievement events (unlock badges are App-layer, not part of ReaderAgent).
    var achievements: AchievementModel?
    private let sessions: ReadingSessionService
    let readium: ReadiumServices
    var initialLocatorJSON: Data?
    var errorMessage: String?
    var preferences: ReaderPreferences = .default
    var highlights: [Highlight] = []
    var notes: [Note] = []
    private(set) var textAnnotations: [TextAnnotation] = []
    var searchResults: [ReaderSearchResult] = []
    var isSearching = false
    var chapters: [ReaderChapter] = []
    var currentChapterTitle: String?
    var currentChapterID: String?
    var progress: Double = 0
    var showsControls = true
    var jumpTargetJSON: Data?
    var annotationMenu: ReaderAnnotationMenu?
    var noteEditorRequest: ReaderNoteEditorRequest?
    var helpPresentation: ReaderHelpPresentation?
    var transientNotice: ReaderTransientNotice?
    private var pendingHighlightAfterJumpID: UUID?
    var contextReflection: SessionReflectionModel?
    var bookThoughts: [ReaderBookThoughtItem] = []
    var reflectionMode: ReaderReflectionMode = .hidden
    var reflectionSession: SessionReflectionModel?
    var reflectionDrawerDetent: ReflectionDrawerDetent = .compact35
    var reflectionFocusRequested = false
    var liveAudioLevel: Float = 0
    var reflectionEchoText: String = ""
    var reflectionStatusNotice: String?
    var isAwaitingVoiceFinal = false
    var reflectionAnchorSnapshot: ReflectionAnchorSnapshot?
    @ObservationIgnored private var reflectionAnchorCollector: ReflectionAnchorCollector?
    @ObservationIgnored private var reflectionRecorder = VoiceReflectionRecorder()
    @ObservationIgnored private var voiceObservationTask: Task<Void, Never>?
    @ObservationIgnored private var voiceTextBeforeTake = ""
    @ObservationIgnored private var voiceAudioDraftsBeforeTake: [URL] = []
    @ObservationIgnored private var userRequestedVoiceStop = false
    @ObservationIgnored private var voiceAutoContinueCount = 0
    @ObservationIgnored private var isAutoContinuingVoice = false
    @ObservationIgnored private var reflectionAudioStore = AudioFileStore.live()
    @ObservationIgnored private var reflectionDraftStore = ReflectionDraftStore()
    @ObservationIgnored private var reflectionGeneration: UInt64 = 0
    private(set) var currentLocator: BookLocator?
    private(set) var canNavigateBack = false
    private(set) var activeSession: ReadingSession?
    private(set) var isPrepared = false
    /// The first chapter has painted. Until it does, the web view still holds
    /// WebKit's default 980pt viewport (Readium injects its own `viewport` meta
    /// on `load`), which is wider than the screen and can be dragged sideways
    /// in scroll mode. The reader keeps its opening cover over that window.
    private(set) var hasRenderedFirstPage = false
    /// Called by the Readium bridge once the chapter it hosts has painted.
    func markFirstPageRendered() { hasRenderedFirstPage = true }
    @ObservationIgnored var searchHandler: (@MainActor (String) async throws -> [ReaderSearchResult])?
    @ObservationIgnored private var positionSaveTask: Task<Void, Never>?
    @ObservationIgnored private var positionState = LatestValueState<ReadingPosition>()
    @ObservationIgnored private var preferenceSaveTask: Task<Void, Never>?
    @ObservationIgnored private var preferenceState = LatestValueState<ReaderPreferences>()
    @ObservationIgnored private var searchState = LatestRequestState()
    @ObservationIgnored private var locatorHistory = LocatorHistory()
    @ObservationIgnored private var noteSaveTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var noteSaveGenerations: [UUID: UInt64] = [:]
    @ObservationIgnored private var deferredPreparationTask: Task<Void, Never>?
    @ObservationIgnored private var helpSession: ReaderHelpModel?
    @ObservationIgnored var onSelectionFinished: (() -> Void)?
    /// Phase-0 perf anchor: set by ReaderScreen when the cover opens; the
    /// coordinator records readerOpen = now → first locationDidChange.
    @ObservationIgnored var perfOpenBeganAt: CFTimeInterval = 0
    /// Matching `os_signpost` interval for `readerOpen`, so XCTest's
    /// `XCTOSSignpostMetric` can baseline the same number the diagnostics
    /// screen shows.
    @ObservationIgnored var perfOpenInterval: Perf.Interval?

    init(
        book: Book,
        fileURL: URL,
        repository: any ReadingRepository,
        books: any BookRepository,
        sessions: ReadingSessionService,
        reflections: any ReflectionRepository,
        readerAgent: ReaderAgent,
        readerHelpService: ReaderHelpService,
        textAnnotations: any TextAnnotationRepository,
        makePolishService: (@MainActor () async -> TranscriptPolishService?)? = nil,
        requestedLocator: BookLocator? = nil,
        readium: ReadiumServices
    ) {
        self.book = book; self.fileURL = fileURL; self.repository = repository; self.books = books
        self.sessions = sessions; reflectionRepository = reflections
        self.readerAgent = readerAgent
        self.readerHelpService = readerHelpService
        self.textAnnotationRepository = textAnnotations
        self.makePolishService = makePolishService
        self.readium = readium
        if let requestedLocator {
            initialLocatorJSON = requestedLocator.json
            currentLocator = requestedLocator
            progress = requestedLocator.totalProgression ?? 0
        }
    }
    func prepare() async {
        guard !isPrepared else { return }
        // Begin EPUB parsing before the small DB gate. ReadiumServices joins
        // this task when the navigator asks for the same publication.
        readium.preload(fileURL, allowUserInteraction: true)
        do {
            // Only position and preferences gate navigator construction. The
            // remaining reads are presentation data and can settle after the
            // first frame is already on screen.
            async let positionTask = repository.position(for: book.id)
            async let preferencesTask = repository.preferences(for: book.id)
            let (position, loadedPreferences) = try await (positionTask, preferencesTask)
            try Task.checkCancellation()
            if initialLocatorJSON == nil {
                initialLocatorJSON = position?.locator.json
                currentLocator = position?.locator
                progress = position?.locator.totalProgression ?? 0
            }
            preferences = loadedPreferences
            isPrepared = true

            let annotations = textAnnotationRepository
            let books = self.books
            let bookID = book.id
            deferredPreparationTask = Task { [weak self] in
                do {
                    let loadedAnnotations = try await annotations.annotations(for: bookID)
                    try Task.checkCancellation()
                    guard let self else { return }
                    self.textAnnotations = loadedAnnotations
                    self.refreshAnnotationProjections()
                    try await books.markOpened(bookID, at: Date())
                } catch is CancellationError {
                    return
                } catch {
                    self?.errorMessage = error.localizedDescription
                }
            }
        } catch is CancellationError {
            return
        } catch {
            isPrepared = true
            errorMessage = error.localizedDescription
        }
    }
    func save(locator: BookLocator) {
        // Location changes no longer close annotation menus. Readium emits
        // locationDidChange while the webview's layout settles (compensating
        // column reflows, image loading) even though the visible page did not
        // move — on device these landed tens of milliseconds after a menu
        // opened and flashed it away. Menus close on real navigation instead
        // (jumps, taps, menu actions, rotation, backgrounding); a menu left
        // over after a gesture page turn is dismissed by the next content tap.
        currentLocator = locator
        progress = locator.totalProgression ?? progress
        let currentChapter = chapter(for: locator)
        currentChapterTitle = currentChapter?.title ?? currentChapterTitle
        currentChapterID = currentChapter?.id ?? currentChapterID
        positionState.submit(.init(bookID: book.id, locator: locator))
        positionSaveTask?.cancel()
        positionSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(750))
            guard !Task.isCancelled else { return }
            await self?.flushPosition()
        }
        if let activeSession, activeSession.endedAt != nil,
           let end = activeSession.endLocator,
           !end.identifiesSameAnchor(as: locator) {
            self.activeSession = nil
        }
        if reflectionMode != .hidden {
            reflectionAnchorCollector?.recordNavigation(to: locator)
            reflectionAnchorSnapshot = reflectionAnchorCollector?.currentSnapshot()
        }
        if activeSession == nil {
            Task { [weak self] in await self?.startSessionIfNeeded(at: locator) }
        }
        if let pendingHighlightAfterJumpID,
           let highlight = highlights.first(where: { $0.id == pendingHighlightAfterJumpID }),
           highlight.locator.identifiesSameAnchor(as: locator) {
            self.pendingHighlightAfterJumpID = nil
            showHighlightMenu(for: highlight.id, anchor: nil)
        }
    }
    private func annotation(for locator: BookLocator, range: AnnotationRange? = nil) -> TextAnnotation? {
        let resolvedRange = range ?? AnnotationRange(
            bookID: book.id,
            resourceHref: locator.href,
            startLocator: locator,
            endLocator: locator
        )
        return textAnnotations.first { $0.range.rangeKey == resolvedRange.rangeKey }
    }

    private func annotation(forHighlightID id: UUID) -> TextAnnotation? {
        textAnnotations.first { $0.id == id }
    }

    private func annotation(forNoteID id: UUID) -> TextAnnotation? {
        textAnnotations.first { annotation in annotation.notes.contains { $0.id == id } }
    }

    private func replaceAnnotation(_ annotation: TextAnnotation) {
        if let index = textAnnotations.firstIndex(where: { $0.id == annotation.id }) {
            textAnnotations[index] = annotation
        } else {
            textAnnotations.append(annotation)
        }
        textAnnotations.sort { $0.createdAt < $1.createdAt }
        refreshAnnotationProjections()
        Task { [weak self] in
            do { try await self?.textAnnotationRepository.save(annotation: annotation) }
            catch {
                await self?.reloadAnnotations(after: error)
            }
        }
    }

    private func removeAnnotation(id: UUID) {
        textAnnotations.removeAll { $0.id == id }
        refreshAnnotationProjections()
        Task { [weak self] in
            do { try await self?.textAnnotationRepository.deleteAnnotation(id: id) }
            catch {
                await self?.reloadAnnotations(after: error)
            }
        }
    }

    private func refreshAnnotationProjections() {
        highlights = textAnnotations.compactMap { annotation in
            guard let layer = annotation.highlight else { return nil }
            return Highlight(
                id: annotation.id,
                bookID: annotation.range.bookID,
                locator: annotation.range.renderLocator,
                color: layer.color,
                createdAt: layer.createdAt
            )
        }
        notes = textAnnotations.flatMap { annotation in
            annotation.notes.map { entry in
                Note(
                    id: entry.id,
                    bookID: annotation.range.bookID,
                    highlightID: nil,
                    locator: annotation.range.renderLocator,
                    body: entry.body,
                    createdAt: entry.createdAt,
                    updatedAt: entry.updatedAt
                )
            }
        }
        notes.sort { $0.createdAt < $1.createdAt }
    }

    @discardableResult
    func saveHighlight(locator: BookLocator, range: AnnotationRange? = nil, color: HighlightColor) -> Highlight? {
        let now = Date()
        if var existing = annotation(for: locator, range: range) {
            if var highlight = existing.highlight {
                highlight.color = color
                highlight.updatedAt = now
                existing.highlight = highlight
                existing.updatedAt = now
                replaceAnnotation(existing)
            } else {
                existing.highlight = HighlightLayer(color: color, createdAt: now, updatedAt: now)
                existing.updatedAt = now
                replaceAnnotation(existing)
            }
            return highlights.first { $0.id == existing.id }
        }

        let resolvedRange = range ?? AnnotationRange(
            bookID: book.id,
            resourceHref: locator.href,
            startLocator: locator,
            endLocator: locator
        )
        if textAnnotations.contains(where: {
            $0.highlight != nil && $0.range.appearsToOverlapText(with: resolvedRange)
        }) {
            showNotice(.highlightOverlap)
            return nil
        }

        let annotation = TextAnnotation(
            range: resolvedRange,
            highlight: HighlightLayer(color: color, createdAt: now, updatedAt: now),
            createdAt: now,
            updatedAt: now
        )
        replaceAnnotation(annotation)
        let created = highlights.first { $0.id == annotation.id }
        if reflectionMode != .hidden, let created {
            reflectionAnchorCollector?.recordHighlight(locator: locator)
            reflectionAnchorSnapshot = reflectionAnchorCollector?.currentSnapshot()
            reflectionSession?.appendHighlightLink(id: created.id, text: locator.textHighlight)
        }
        return created
    }

    // MARK: Selection toolbar
    //
    // Invariant: the custom selection toolbar is visible exactly while a
    // selection exists in the navigator. Opening it replaces any highlight
    // menu; acting on it closes it and clears the navigator selection.

    func showSelectionMenu(locator: BookLocator, range: AnnotationRange? = nil, text: String, frame: CGRect?) {
        let replacedMenu = annotationMenu != nil
        annotationMenu = .selection(.init(locator: locator, range: range, text: text, frame: frame))
        showsControls = false
        AnnotationLog.event("selection.show frame=\(AnnotationLog.rect(frame)) replacedMenu=\(replacedMenu) text=\"\(text.prefix(24))\"")
    }

    func dismissSelectionMenu() {
        guard case .selection = annotationMenu else { return }
        annotationMenu = nil
        onSelectionFinished?()
        AnnotationLog.event("selection.dismiss (catcher tap)")
    }

    func createHighlightFromSelection(with color: HighlightColor) {
        guard case .selection(let context) = annotationMenu else { return }
        annotationMenu = nil
        onSelectionFinished?()
        preferences.lastUsedHighlightColor = color
        savePreferences()
        if saveHighlight(locator: context.locator, range: context.range, color: color) != nil {
            AnnotationHaptics.highlightCreated()
        }
    }

    func beginNoteFromSelection() {
        guard case .selection(let context) = annotationMenu else { return }
        annotationMenu = nil
        onSelectionFinished?()
        let now = Date()
        let resolvedRange = context.range ?? AnnotationRange(
            bookID: book.id,
            resourceHref: context.locator.href,
            startLocator: context.locator,
            endLocator: context.locator
        )
        var annotation = annotation(for: context.locator, range: resolvedRange) ?? TextAnnotation(
            range: resolvedRange,
            createdAt: now,
            updatedAt: now
        )
        let entry = NoteEntry(body: "", createdAt: now, updatedAt: now)
        annotation.notes.append(entry)
        annotation.updatedAt = now
        replaceAnnotation(annotation)
        openNoteEditor(.note(entry.id))
    }

    /// Opens the note editor for a highlight's note or a standalone note.
    func openNoteEditor(_ target: ReaderNoteEditorTarget) {
        noteEditorRequest = ReaderNoteEditorRequest(target: target)
    }

    func copySelection() {
        guard case .selection(let context) = annotationMenu else { return }
        UIPasteboard.general.string = context.text
        annotationMenu = nil
        onSelectionFinished?()
        showNotice(.copied)
    }

    func reflectOnSelection() {
        guard case .selection(let context) = annotationMenu else { return }
        annotationMenu = nil
        onSelectionFinished?()
        Task {
            await startAmbientReflection(
                at: context.locator,
                isExactSelection: true,
                startListening: true
            )
        }
    }

    func askAgentFromSelection() {
        guard case .selection(let context) = annotationMenu else { return }
        annotationMenu = nil
        onSelectionFinished?()

        let helpModel: ReaderHelpModel
        if let existing = helpSession, existing.anchor.identifiesSameAnchor(as: context.locator) {
            helpModel = existing
        } else {
            let anchor = context.locator
            let excerpt = context.text
            helpModel = ReaderHelpModel(
                book: book,
                anchor: anchor,
                selectedText: excerpt,
                chapterTitle: currentChapterTitle,
                service: readerHelpService
            ) { [weak self] turns in
                guard let self else { throw ReaderHelpModelError.readerUnavailable }
                try await self.saveHelpAsThought(
                    anchor: anchor,
                    range: context.range,
                    selectedText: excerpt,
                    turns: turns
                )
            }
            helpSession = helpModel
        }
        Perf.shared.event("readerHelp.present")
        helpPresentation = ReaderHelpPresentation(model: helpModel)
    }

    // MARK: Highlight menu

    /// Stray events from the very tap that opened the menu (a pointer-derived
    /// `didTapAt` or a duplicated decoration activation can race the menu
    /// opening when the webview's decoration layout settles mid-tap) must not
    /// close it again. Human re-taps always land later than this window.
    static let highlightMenuGraceInterval: TimeInterval = 0.35
    @ObservationIgnored private var highlightMenuOpenedAt: TimeInterval = 0

    func showHighlightMenu(for id: UUID, anchor: CGRect?) {
        guard highlights.contains(where: { $0.id == id }) else {
            AnnotationLog.event("menu.show id=\(AnnotationLog.id(id)) anchor=\(AnnotationLog.rect(anchor)) → rejected: highlight missing")
            return
        }
        if case .highlight(let current, _) = annotationMenu, current == id, anchor != nil {
            let sinceOpen = CFAbsoluteTimeGetCurrent() - highlightMenuOpenedAt
            let since = String(format: "%.3f", sinceOpen)
            if sinceOpen <= Self.highlightMenuGraceInterval {
                AnnotationLog.event("menu.reactivate id=\(AnnotationLog.id(id)) sinceOpen=\(since) → ignored (grace)")
                return
            }
            AnnotationLog.event("menu.reactivate id=\(AnnotationLog.id(id)) sinceOpen=\(since) → toggled closed")
            annotationMenu = nil
            return
        }
        let replacedSelection: Bool
        if case .selection = annotationMenu { replacedSelection = true } else { replacedSelection = false }
        annotationMenu = .highlight(id: id, anchor: anchor)
        highlightMenuOpenedAt = CFAbsoluteTimeGetCurrent()
        showsControls = false
        AnnotationLog.event("menu.open id=\(AnnotationLog.id(id)) anchor=\(AnnotationLog.rect(anchor)) replacedSelection=\(replacedSelection)")
    }

    /// Outcome of a tap-driven close attempt: the menu was dismissed, the tap
    /// fell inside the grace window (swallow it, do not toggle the chrome
    /// either), or there was no menu at all.
    enum HighlightMenuClose {
        case closed
        case deferred
        case absent
    }

    /// Dismisses a visible highlight menu on a content tap; the result tells
    /// the caller whether the same tap may still toggle the reader chrome.
    func closeHighlightMenu() -> HighlightMenuClose {
        let identifier: String
        switch annotationMenu {
        case .highlight(let current, _):
            identifier = AnnotationLog.id(current)
        case .conflict(let conflict):
            identifier = "conflict:\(AnnotationLog.id(conflict.noteID)):\(AnnotationLog.id(conflict.highlightID))"
        default:
            return .absent
        }

        let sinceOpen = CFAbsoluteTimeGetCurrent() - highlightMenuOpenedAt
        let since = String(format: "%.3f", sinceOpen)
        guard sinceOpen > Self.highlightMenuGraceInterval else {
            AnnotationLog.event("menu.tapClose id=\(identifier) sinceOpen=\(since) → deferred (grace)")
            return .deferred
        }
        annotationMenu = nil
        AnnotationLog.event("menu.tapClose id=\(identifier) sinceOpen=\(since) → closed")
        return .closed
    }

    func handleHighlightActivation(
        for id: UUID,
        confirmedNoteID: UUID? = nil,
        resolvedPointOverlap: Bool = false,
        anchor: CGRect?
    ) {
        guard let annotation = annotation(forHighlightID: id) else { return }
        let validatedConfirmedNoteID = confirmedNoteID.flatMap { candidate in
            self.annotation(forNoteID: candidate) == nil ? nil : candidate
        }
        let noteID: UUID?
        if let ownNote = annotation.notes.last {
            noteID = ownNote.id
        } else if resolvedPointOverlap {
            noteID = validatedConfirmedNoteID
        } else {
            noteID = overlappingNoteID(for: annotation.range)
        }
        let noteDescription = noteID.map { AnnotationLog.id($0) } ?? "nil"
        AnnotationLog.event("highlight.activate id=\(AnnotationLog.id(id)) ownNotes=\(annotation.notes.count) resolved=\(resolvedPointOverlap) conflictNote=\(noteDescription)")
        Perf.shared.event("annotation.activate kind=highlight id=\(AnnotationLog.id(id)) overlapNote=\(noteDescription)")
        if let noteID {
            showAnnotationConflict(noteID: noteID, highlightID: id, anchor: anchor)
        } else {
            showHighlightMenu(for: id, anchor: anchor)
        }
    }

    func handleNoteActivation(
        for id: UUID,
        confirmedHighlightID: UUID? = nil,
        resolvedPointOverlap: Bool = false,
        anchor: CGRect?
    ) {
        guard let annotation = annotation(forNoteID: id) else { return }
        let validatedConfirmedHighlightID = confirmedHighlightID.flatMap { candidate in
            self.annotation(forHighlightID: candidate) == nil ? nil : candidate
        }
        if let validatedConfirmedHighlightID {
            AnnotationLog.event("note.activate id=\(AnnotationLog.id(id)) conflictHighlight=\(AnnotationLog.id(validatedConfirmedHighlightID)) pointHit=true")
            Perf.shared.event("annotation.activate kind=note id=\(AnnotationLog.id(id)) overlapHighlight=\(AnnotationLog.id(validatedConfirmedHighlightID)) pointHit=true")
            showAnnotationConflict(noteID: id, highlightID: validatedConfirmedHighlightID, anchor: anchor)
            return
        }
        if annotation.highlight != nil {
            AnnotationLog.event("note.activate id=\(AnnotationLog.id(id)) conflictHighlight=\(AnnotationLog.id(annotation.id)) sameRange=true")
            Perf.shared.event("annotation.activate kind=note id=\(AnnotationLog.id(id)) overlapHighlight=\(AnnotationLog.id(annotation.id)) sameRange=true")
            showAnnotationConflict(noteID: id, highlightID: annotation.id, anchor: anchor)
            return
        }
        if resolvedPointOverlap {
            AnnotationLog.event("note.activate id=\(AnnotationLog.id(id)) conflictHighlight=nil resolved=true")
            Perf.shared.event("annotation.activate kind=note id=\(AnnotationLog.id(id)) overlapHighlight=nil resolved=true")
            openNoteEditor(.note(id))
            return
        }
        if let overlappingHighlight = textAnnotations.first(where: {
            $0.highlight != nil && $0.range.appearsToOverlapText(with: annotation.range)
        }) {
            AnnotationLog.event("note.activate id=\(AnnotationLog.id(id)) conflictHighlight=\(AnnotationLog.id(overlappingHighlight.id)) sameRange=false")
            Perf.shared.event("annotation.activate kind=note id=\(AnnotationLog.id(id)) overlapHighlight=\(AnnotationLog.id(overlappingHighlight.id)) sameRange=false")
            showAnnotationConflict(noteID: id, highlightID: overlappingHighlight.id, anchor: anchor)
            return
        }
        AnnotationLog.event("note.activate id=\(AnnotationLog.id(id)) conflictHighlight=nil")
        Perf.shared.event("annotation.activate kind=note id=\(AnnotationLog.id(id)) overlapHighlight=nil")
        openNoteEditor(.note(id))
    }

    private func overlappingNoteID(for range: AnnotationRange) -> UUID? {
        let candidates = textAnnotations
            .filter { !$0.notes.isEmpty && $0.range.appearsToOverlapText(with: range) }
            .sorted { $0.updatedAt > $1.updatedAt }
        return candidates.first?.notes.last?.id
    }

    func chooseNoteFromConflict(_ conflict: ReaderAnnotationConflict) {
        annotationMenu = nil
        openNoteEditor(.note(conflict.noteID))
    }

    func chooseHighlightFromConflict(_ conflict: ReaderAnnotationConflict) {
        annotationMenu = nil
        showHighlightMenu(for: conflict.highlightID, anchor: conflict.anchor)
    }

    func hasNote(forHighlightID id: UUID) -> Bool {
        annotation(forHighlightID: id)?.notes.isEmpty == false
    }

    func openNote(forHighlightID id: UUID) {
        openThought(forHighlightID: id)
    }

    /// Unified v0.5 highlight action: if the highlight owns a legacy NoteEntry,
    /// keep it accessible; otherwise launch a thought anchored to that highlight.
    func openThought(forHighlightID id: UUID) {
        dismissHighlightMenu()
        if let note = annotation(forHighlightID: id)?.notes.first {
            openNoteEditor(.note(note.id))
            return
        }
        guard let highlight = highlights.first(where: { $0.id == id }) else { return }
        Task {
            await startAmbientReflection(
                at: highlight.locator,
                isExactSelection: true,
                startListening: true
            )
            reflectionSession?.appendHighlightLink(id: highlight.id, text: highlight.locator.textHighlight)
        }
    }

    private func showAnnotationConflict(noteID: UUID, highlightID: UUID, anchor: CGRect?) {
        annotationMenu = .conflict(.init(noteID: noteID, highlightID: highlightID, anchor: anchor))
        highlightMenuOpenedAt = CFAbsoluteTimeGetCurrent()
        showsControls = false
        AnnotationLog.event("conflict.open note=\(AnnotationLog.id(noteID)) highlight=\(AnnotationLog.id(highlightID)) anchor=\(AnnotationLog.rect(anchor))")
    }

    /// Immediate programmatic dismissal (menu buttons, deletion) — no grace.
    func dismissHighlightMenu() {
        guard case .highlight(let current, _) = annotationMenu else { return }
        annotationMenu = nil
        AnnotationLog.event("menu.dismiss id=\(AnnotationLog.id(current)) (programmatic)")
    }

    func changeHighlightColor(_ id: UUID, to color: HighlightColor) {
        guard var annotation = annotation(forHighlightID: id),
              var highlight = annotation.highlight,
              highlight.color != color else { return }
        preferences.lastUsedHighlightColor = color
        savePreferences()
        highlight.color = color
        highlight.updatedAt = Date()
        annotation.highlight = highlight
        annotation.updatedAt = Date()
        replaceAnnotation(annotation)
    }

    /// Removes only the highlight layer. NoteEntry values stay on the same
    /// TextAnnotation and remain visible as underline annotations.
    func deleteHighlightWithUndo(_ id: UUID) {
        guard var annotation = annotation(forHighlightID: id) else { return }
        let snapshot = annotation
        dismissHighlightMenu()
        annotation.highlight = nil
        annotation.updatedAt = Date()
        if annotation.isEmpty {
            removeAnnotation(id: annotation.id)
        } else {
            replaceAnnotation(annotation)
        }
        AnnotationHaptics.annotationDeleted()
        showNotice(.deletedHighlight(snapshot))
    }

    // MARK: Transient annotation UI

    /// Closes annotation menus. Called on navigation, rotation, and scene
    /// changes where stale screen coordinates would anchor UI to nothing.
    func clearTransientAnnotationUI(reason: String) {
        if case .selection = annotationMenu { onSelectionFinished?() }
        let hadMenu = annotationMenu != nil
        annotationMenu = nil
        if hadMenu {
            AnnotationLog.event("menu.clear reason=\(reason)")
        }
    }

    func showNotice(_ kind: ReaderTransientNotice.Kind) {
        transientNotice = ReaderTransientNotice(kind: kind)
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.transientNotice = nil
        }
    }

    func clearNotice() {
        noticeTask?.cancel()
        noticeTask = nil
        transientNotice = nil
    }

    func undoNotice() {
        guard let notice = transientNotice else { return }
        switch notice.kind {
        case .copied, .returnedToSource, .highlightOverlap:
            clearNotice()
        case .deletedHighlight(let snapshot), .deletedNote(let snapshot):
            clearNotice()
            replaceAnnotation(snapshot)
        }
    }

    func update(highlight: Highlight, color: HighlightColor) {
        changeHighlightColor(highlight.id, to: color)
    }

    func saveNote(for highlight: Highlight, body: String) {
        guard var annotation = annotation(forHighlightID: highlight.id) else { return }
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let now = Date()
        annotation.notes.append(NoteEntry(body: trimmed, createdAt: now, updatedAt: now))
        annotation.updatedAt = now
        replaceAnnotation(annotation)
    }

    /// Saves a satisfactory temporary "问 AI" thread directly into unified 想法
    /// (`Reflection`) with strict user/agent provenance (PRD P2 / P9): the root
    /// reflection holds only the quoted excerpt and user question, while AI
    /// replies are stored as `.agentGenerated` messages so Thoughts never
    /// double-replies and Brain never mistakes AI prose for user beliefs.
    func saveHelpAsThought(
        anchor: BookLocator,
        range: AnnotationRange? = nil,
        selectedText: String,
        turns: [ReaderHelpTurn]
    ) async throws {
        let mappedTurns = turns.map { turn in
            HelpThoughtTurn(role: turn.role == .user ? .user : .agent, content: turn.content)
        }
        let service = HelpThoughtSubmissionService(repository: reflectionRepository)
        let linkedIDs = annotation(for: anchor, range: range).flatMap { item in
            item.highlight != nil ? [item.id] : nil
        } ?? []
        _ = try await service.submit(HelpThoughtDraft(
            bookID: book.id,
            sessionID: activeSession?.id,
            locator: anchor,
            selectedExcerpt: selectedText,
            turns: mappedTurns,
            linkedHighlightIDs: linkedIDs
        ))
        NotificationCenter.default.post(name: .reflectionArchiveDidChange, object: nil)
        Haptics.reflectionSaved()
        await loadBookThoughts()
    }

    /// Loads this book's persisted thoughts (`Reflection`) and their locator
    /// evidence so the unified 「痕迹」 list shows thoughts, highlights, and
    /// legacy notes together.
    func loadBookThoughts() async {
        do {
            let list = try await reflectionRepository.reflections(for: book.id)
            var items: [ReaderBookThoughtItem] = []
            items.reserveCapacity(list.count)
            for reflection in list {
                let locators = (try? await reflectionRepository.evidence(for: reflection.id))?
                    .filter { $0.sourceType == .bookLocator }
                    .compactMap(\.locator) ?? []
                items.append(ReaderBookThoughtItem(
                    reflection: reflection,
                    primaryLocator: locators.first,
                    visitedLocators: Array(locators.dropFirst())
                ))
            }
            bookThoughts = items
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Opens an existing persisted thought right inside the non-modal drawer
    /// (and navigates to its primary anchor when present).
    func openSavedThought(_ item: ReaderBookThoughtItem) {
        let anchor = item.primaryLocator ?? currentLocator
        guard let anchor else { return }
        let syntheticSession = ReadingSession(
            id: item.reflection.sessionID ?? ReadingSessionID(),
            bookID: book.id,
            startedAt: item.reflection.createdAt,
            endedAt: item.reflection.createdAt,
            startLocator: anchor,
            endLocator: anchor
        )
        let sessionModel = SessionReflectionModel(
            book: book,
            summary: SessionEndingSummary(session: syntheticSession),
            locator: anchor,
            additionalLocators: item.visitedLocators,
            reflectionRepository: reflectionRepository,
            readerAgent: readerAgent,
            makePolishService: makePolishService,
            achievements: achievements,
            recordAgentDiscussion: agentDiscussionRecorder
        )
        sessionModel.attachExistingReflection(item.reflection)
        var collector = ReflectionAnchorCollector(primary: anchor)
        for visited in item.visitedLocators {
            collector.recordHighlight(locator: visited)
        }
        reflectionAnchorCollector = collector
        reflectionAnchorSnapshot = collector.currentSnapshot()
        reflectionSession = sessionModel
        reflectionStatusNotice = nil
        reflectionFocusRequested = false
        showsControls = false
        reflectionMode = .drawer
        reflectionDrawerDetent = .half55
        if let primary = item.primaryLocator {
            jump(to: primary)
        }
    }

    @discardableResult
    func appendNoteEntry(after noteID: UUID) -> UUID? {
        guard var annotation = annotation(forNoteID: noteID) else { return nil }
        let now = Date()
        let entry = NoteEntry(body: "", createdAt: now, updatedAt: now)
        annotation.notes.append(entry)
        annotation.updatedAt = now
        replaceAnnotation(annotation)
        return entry.id
    }

    func update(note: Note, body: String) {
        guard var annotation = annotation(forNoteID: note.id),
              let index = annotation.notes.firstIndex(where: { $0.id == note.id }) else { return }
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            deleteNoteWithUndo(note)
            return
        }
        annotation.notes[index].body = trimmed
        annotation.notes[index].updatedAt = Date()
        annotation.updatedAt = Date()
        replaceAnnotation(annotation)
    }

    /// Removes one NoteEntry with one-tap undo. Other entries and highlight
    /// layers on the same annotation remain untouched.
    func deleteNoteWithUndo(_ note: Note) {
        guard var annotation = annotation(forNoteID: note.id) else { return }
        let snapshot = annotation
        annotation.notes.removeAll { $0.id == note.id }
        annotation.updatedAt = Date()
        if annotation.isEmpty {
            removeAnnotation(id: annotation.id)
        } else {
            replaceAnnotation(annotation)
        }
        showNotice(.deletedNote(snapshot))
    }

    /// Waits for any debounced note writes so dismissal cannot lose the last
    /// keystrokes. User output is the product's most important data (PRD P2).
    func flushNoteSaves() async {
        let tasks = Array(noteSaveTasks.values)
        for task in tasks {
            await task.value
        }
    }
    func jump(to locator: BookLocator) {
        // Explicit app navigation (TOC/search/annotation) moves the content
        // under any open menu — close it here, since location changes no
        // longer close menus (they carry layout-settle noise).
        clearTransientAnnotationUI(reason: "jump")
        if let currentLocator, !currentLocator.identifiesSameAnchor(as: locator) {
            locatorHistory.record(currentLocator)
            canNavigateBack = locatorHistory.canGoBack
        }
        jumpTargetJSON = locator.json
        showsControls = false
    }

    func jumpToHighlight(_ id: UUID) {
        guard let highlight = highlights.first(where: { $0.id == id }) else { return }
        pendingHighlightAfterJumpID = id
        jump(to: highlight.locator)
    }

    func navigateBack() {
        guard let locator = locatorHistory.pop() else { return }
        clearTransientAnnotationUI(reason: "navigateBack")
        canNavigateBack = locatorHistory.canGoBack
        jumpTargetJSON = locator.json
        showsControls = false
    }
    func search(_ query: String) async {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, let searchHandler else {
            searchState.invalidate()
            searchResults = []
            isSearching = false
            return
        }
        let token = searchState.begin()
        isSearching = searchState.isLoading
        do {
            let results = try await searchHandler(query)
            guard searchState.finish(token) else { return }
            searchResults = results
            isSearching = searchState.isLoading
        } catch is CancellationError {
            guard searchState.finish(token) else { return }
            isSearching = searchState.isLoading
        } catch {
            guard searchState.finish(token) else { return }
            isSearching = searchState.isLoading
            errorMessage = error.localizedDescription
        }
    }
    func flushPosition() async {
        // Do not cancel `positionSaveTask` here: this method is also called
        // from that task, and cancelling it made GRDB's async write throw
        // CancellationError before committing. The debounced save then never
        // landed and only the background/exit flush persisted the position.
        positionSaveTask = nil
        while let target = positionState.beginWrite() {
            do {
                try await repository.save(position: target.value)
                positionState.didWrite(target, succeeded: true)
            } catch is CancellationError {
                positionState.didWrite(target, succeeded: false)
                return
            } catch {
                positionState.didWrite(target, succeeded: false)
                errorMessage = error.localizedDescription
                return
            }
        }
    }
    func savePreferences() {
        preferenceState.submit(preferences)
        preferenceSaveTask?.cancel()
        preferenceSaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await self?.flushPreferences()
        }
    }
    func flushPreferences() async {
        // Same self-cancellation trap as `flushPosition()`: the debounce task
        // calls this method, so cancelling `preferenceSaveTask` aborted the
        // write it was about to perform.
        preferenceSaveTask = nil
        while let target = preferenceState.beginWrite() {
            do {
                try await repository.save(preferences: target.value, for: book.id)
                preferenceState.didWrite(target, succeeded: true)
            } catch is CancellationError {
                preferenceState.didWrite(target, succeeded: false)
                return
            } catch {
                preferenceState.didWrite(target, succeeded: false)
                errorMessage = error.localizedDescription
                return
            }
        }
    }
    /// Highlights created within a session's window. Used for the session
    /// highlight count and for linking highlight IDs into the Reflection/Journal.
    func highlights(in session: ReadingSession) -> [Highlight] {
        highlights.filter { $0.createdAt >= session.startedAt }
    }

    func jump(to chapter: ReaderChapter) {
        if let locator = try? BookLocator(
            json: chapter.locatorJSON,
            href: chapter.href,
            progression: chapter.progression
        ) {
            jump(to: locator)
        } else {
            jumpTargetJSON = chapter.locatorJSON
        }
        currentChapterTitle = chapter.title
        currentChapterID = chapter.id
    }
    func toggleControls() {
        showsControls.toggle()
    }
    func hideControls() { showsControls = false }
    func endReadingSession() async -> SessionEndingSummary? {
        guard let locator = currentLocator else { return nil }
        do {
            await flushPosition()
            let session: ReadingSession
            if let activeSession {
                session = activeSession
            } else {
                session = try await sessions.start(bookID: book.id, at: locator)
                activeSession = session
            }
            let completed = try await sessions.end(
                id: session.id,
                at: locator,
                highlightCount: highlights(in: session).count,
                noteCount: notes.filter { $0.createdAt >= session.startedAt }.count
            )
            activeSession = completed
            return SessionEndingSummary(session: completed)
        } catch is CancellationError {
            return nil
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    /// FIX-01: hook that counts one user-initiated agent discussion (reflection
    /// submission or follow-up send) against the reading session.
    var agentDiscussionRecorder: AgentDiscussionRecorder? {
        let sessions = sessions
        return { sessionID in
            _ = try? await sessions.recordAgentDiscussion(id: sessionID)
        }
    }

    func reflect(on locator: BookLocator) async {
        await startAmbientReflection(at: locator, isExactSelection: true, startListening: true)
    }

    // MARK: - v0.5 Ambient Voice Reflection & Multi-Detent Drawer

    /// Launches or resumes the unified in-reader reflection flow.
    /// Defaults to zero-drawer ambient voice listening whenever the on-device
    /// speech model is available; otherwise opens the drawer cleanly with an
    /// actionable message so typing is never blocked.
    func startAmbientReflection(
        at explicitLocator: BookLocator? = nil,
        isExactSelection: Bool = false,
        startListening: Bool = true
    ) async {
        guard let anchorLocator = explicitLocator ?? currentLocator else { return }
        clearTransientAnnotationUI(reason: "reflection")
        showsControls = false

        // If a saved conversation is still sitting collapsed, start a fresh thought.
        if let existing = reflectionSession, existing.reflection != nil {
            reflectionSession = nil
            reflectionAnchorCollector = nil
            reflectionAnchorSnapshot = nil
        }

        let session: ReadingSession
        if let activeSession, activeSession.endedAt == nil {
            session = activeSession
        } else {
            do {
                session = try await sessions.start(bookID: book.id, at: anchorLocator)
                activeSession = session
            } catch is CancellationError {
                return
            } catch {
                errorMessage = error.localizedDescription
                return
            }
        }

        let model = ensureReflectionSession(
            for: session,
            anchorLocator: anchorLocator,
            isExactSelection: isExactSelection
        )
        await model.refreshPolish()

        if !startListening {
            reflectionStatusNotice = nil
            reflectionMode = .drawer
            reflectionDrawerDetent = .compact35
            reflectionFocusRequested = true
            return
        }

        let configuration = speechConfiguration(for: model)
        let availability = configuration.availability
        guard availability.isAvailable else {
            reflectionStatusNotice = availability.message
            reflectionMode = .drawer
            reflectionDrawerDetent = .compact35
            reflectionFocusRequested = true
            return
        }

        reflectionStatusNotice = nil
        beginVoiceTake(on: model, configuration: configuration)
    }

    func resumeVoiceReflection() async {
        guard let model = reflectionSession, model.reflection == nil else { return }
        let configuration = speechConfiguration(for: model)
        let availability = configuration.availability
        guard availability.isAvailable else {
            reflectionStatusNotice = availability.message
            reflectionMode = .drawer
            reflectionDrawerDetent = .compact35
            reflectionFocusRequested = true
            return
        }
        reflectionFocusRequested = false
        showsControls = false
        reflectionStatusNotice = nil
        beginVoiceTake(on: model, configuration: configuration)
    }

    func openKeyboardInReflection() {
        if reflectionRecorder.isRecording || reflectionMode == .listening {
            userRequestedVoiceStop = true
            stopVoiceAndMoveToDrawer(requestKeyboard: true)
            return
        }
        reflectionMode = .drawer
        if reflectionDrawerDetent == .collapsed {
            reflectionDrawerDetent = .compact35
        }
        reflectionFocusRequested = true
    }

    func confirmVoiceTake() {
        guard reflectionMode == .listening else { return }
        userRequestedVoiceStop = true
        stopVoiceAndMoveToDrawer(requestKeyboard: false)
    }

    func cancelAmbientVoiceTake() {
        reflectionGeneration &+= 1
        userRequestedVoiceStop = true
        isAutoContinuingVoice = false
        voiceObservationTask?.cancel()
        voiceObservationTask = nil
        reflectionRecorder.cancel()
        liveAudioLevel = 0
        reflectionEchoText = ""
        isAwaitingVoiceFinal = false

        let hadPriorText = !voiceTextBeforeTake.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if hadPriorText, let model = reflectionSession {
            model.text = voiceTextBeforeTake
            model.audioDraftURLs = voiceAudioDraftsBeforeTake
            reflectionRecorder.restoreDraftAudioURLs(voiceAudioDraftsBeforeTake)
            reflectionMode = .drawer
            reflectionDrawerDetent = .compact35
        } else {
            reflectionSession?.discardDraftAudioFiles()
            reflectionDraftStore.clear(bookID: book.id)
            reflectionSession = nil
            reflectionAnchorCollector = nil
            reflectionAnchorSnapshot = nil
            reflectionMode = .hidden
            showsControls = true
        }
    }

    func collapseReflectionDrawer() {
        reflectionFocusRequested = false
        reflectionDrawerDetent = .collapsed
    }

    func expandReflectionDrawerFromCollapsed() {
        reflectionDrawerDetent = .compact35
    }

    /// Slides the drawer completely away (`hidden`). Empty drafts are discarded;
    /// non-empty drafts are saved silently so nothing is lost and the book stays unobstructed.
    func hideReflectionDrawer() {
        reflectionFocusRequested = false
        if let model = reflectionSession, model.reflection == nil {
            let hasText = !model.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasAudio = !model.audioDraftURLs.isEmpty
            if hasText || hasAudio {
                persistPendingReflectionDraftIfNeeded()
                reflectionMode = .hidden
                reflectionDrawerDetent = .compact35
            } else {
                discardReflectionDraft()
            }
            return
        }
        dismissCompletedReflectionDrawer()
    }

    func dismissCompletedReflectionDrawer() {
        reflectionFocusRequested = false
        reflectionSession = nil
        reflectionAnchorCollector = nil
        reflectionAnchorSnapshot = nil
        reflectionStatusNotice = nil
        reflectionEchoText = ""
        reflectionMode = .hidden
        reflectionDrawerDetent = .compact35
    }

    func discardReflectionDraft() {
        reflectionGeneration &+= 1
        userRequestedVoiceStop = true
        isAutoContinuingVoice = false
        voiceObservationTask?.cancel()
        voiceObservationTask = nil
        reflectionRecorder.cancel()
        reflectionSession?.discardDraftAudioFiles()
        reflectionDraftStore.clear(bookID: book.id)
        liveAudioLevel = 0
        reflectionEchoText = ""
        reflectionStatusNotice = nil
        isAwaitingVoiceFinal = false
        reflectionFocusRequested = false
        reflectionSession = nil
        reflectionAnchorCollector = nil
        reflectionAnchorSnapshot = nil
        reflectionMode = .hidden
        reflectionDrawerDetent = .compact35
    }

    /// Saves the current unsaved reflection draft silently (no alerts, no loss).
    /// Called on reader exit (`×`) and app backgrounding.
    func persistPendingReflectionDraftIfNeeded() {
        guard let model = reflectionSession, model.reflection == nil else { return }
        if reflectionRecorder.isRecording {
            userRequestedVoiceStop = true
            reflectionRecorder.stop()
            voiceObservationTask?.cancel()
            voiceObservationTask = nil
            liveAudioLevel = 0
            model.audioDraftURLs = reflectionRecorder.draftAudioURLs
        }
        let snapshot = reflectionAnchorCollector?.currentSnapshot()
            ?? ReflectionAnchorSnapshot(primary: model.locator, visited: model.additionalLocators)
        let pending = model.makePendingDraft(
            primaryLocator: snapshot.primary,
            visitedLocators: snapshot.visited
        )
        reflectionDraftStore.save(pending)
    }

    /// Stops live capture cleanly right before closing the reader (zero interception).
    func prepareReflectionForExit() {
        persistPendingReflectionDraftIfNeeded()
        reflectionGeneration &+= 1
        voiceObservationTask?.cancel()
        voiceObservationTask = nil
        liveAudioLevel = 0
        isAwaitingVoiceFinal = false
        reflectionMode = .hidden
        reflectionFocusRequested = false
        reflectionAnchorCollector = nil
        reflectionAnchorSnapshot = nil
    }

    /// Finalizes dwell-filtered anchors into the session model right before submission.
    func prepareReflectionForSubmission() {
        guard let model = reflectionSession else { return }
        if let snapshot = reflectionAnchorCollector?.finalize() {
            model.locator = snapshot.primary
            model.additionalLocators = snapshot.visited
            reflectionAnchorSnapshot = snapshot
        }
    }

    /// Navigates to a citation or anchor and collapses the drawer so the target
    /// passage is immediately visible instead of hidden beneath an opaque sheet.
    func revealSource(locator: BookLocator) {
        jump(to: locator)
        showNotice(.returnedToSource)
        if reflectionMode == .drawer {
            reflectionFocusRequested = false
            reflectionDrawerDetent = .collapsed
        }
    }

    /// Opens an existing book chapter label for an anchor chip.
    func compactAnchorLabel(for snapshot: ReflectionAnchorSnapshot) -> String {
        let primaryText = snapshot.primary.totalProgression.map { "\(Int(($0 * 100).rounded()))%" } ?? ""
        if snapshot.visited.isEmpty {
            return primaryText.isEmpty ? "↗" : "↗ \(primaryText)"
        }
        return primaryText.isEmpty ? "↗ +\(snapshot.visited.count)" : "↗ \(primaryText) +\(snapshot.visited.count)"
    }

    func anchorLabel(for locator: BookLocator) -> String {
        let chapterTitle = chapter(for: locator)?.title
        let percent = locator.totalProgression.map { "\(Int(($0 * 100).rounded()))%" }
        if let chapterTitle, let percent {
            return "\(chapterTitle) · \(percent)"
        }
        return chapterTitle ?? percent ?? "原文位置"
    }

    private func ensureReflectionSession(
        for session: ReadingSession,
        anchorLocator: BookLocator,
        isExactSelection: Bool
    ) -> SessionReflectionModel {
        if let existing = reflectionSession {
            if isExactSelection {
                reflectionAnchorCollector?.recordHighlight(locator: anchorLocator)
                reflectionAnchorSnapshot = reflectionAnchorCollector?.currentSnapshot()
            }
            return existing
        }

        let sessionHighlights = highlights(in: session)
        let model = SessionReflectionModel(
            book: book,
            summary: SessionEndingSummary(session: session),
            locator: anchorLocator,
            linkedHighlightIDs: sessionHighlights.map(\.id),
            highlightTexts: sessionHighlights.compactMap { $0.locator.textHighlight },
            reflectionRepository: reflectionRepository,
            readerAgent: readerAgent,
            makePolishService: makePolishService,
            achievements: achievements,
            recordAgentDiscussion: agentDiscussionRecorder
        )

        if let pending = reflectionDraftStore.draft(for: book.id), pending.hasContent {
            let urls = pending.audioDraftFileNames.compactMap { name -> URL? in
                guard let url = try? reflectionAudioStore.draftURL(named: name),
                      FileManager.default.fileExists(atPath: url.path) else { return nil }
                return url
            }
            model.applyRestoredDraft(pending, draftAudioURLs: urls)
            reflectionRecorder.restoreDraftAudioURLs(urls)
            var collector = ReflectionAnchorCollector(
                primary: pending.primaryLocator,
                isExactSelection: isExactSelection
            )
            for visited in pending.visitedLocators {
                collector.recordHighlight(locator: visited)
            }
            reflectionAnchorCollector = collector
        } else {
            reflectionAnchorCollector = ReflectionAnchorCollector(
                primary: anchorLocator,
                isExactSelection: isExactSelection
            )
        }
        reflectionAnchorSnapshot = reflectionAnchorCollector?.currentSnapshot()
        reflectionSession = model
        return model
    }

    private func speechConfiguration(for model: SessionReflectionModel) -> SpeechRecognitionConfiguration {
        let terms = SpeechBiasTerms.terms(
            alwaysInclude: [book.title, book.author ?? ""],
            highlightedTexts: model.highlightTexts
        )
        return SpeechRecognitionConfiguration(contextualStrings: terms)
    }

    private func beginVoiceTake(
        on model: SessionReflectionModel,
        configuration: SpeechRecognitionConfiguration
    ) {
        reflectionGeneration &+= 1
        let generation = reflectionGeneration
        userRequestedVoiceStop = false
        voiceAutoContinueCount = 0
        isAutoContinuingVoice = false
        model.prepareForVoiceRecording()
        voiceTextBeforeTake = model.draft.originalText
        voiceAudioDraftsBeforeTake = model.audioDraftURLs
        reflectionEchoText = ""
        isAwaitingVoiceFinal = false
        reflectionRecorder.saveAudio = UserDefaults.standard.object(forKey: "voice.saveAudioByDefault") as? Bool ?? true
        if reflectionRecorder.saveAudio {
            reflectionRecorder.restoreDraftAudioURLs(model.audioDraftURLs)
        }
        reflectionRecorder.recognitionConfiguration = configuration
        reflectionMode = .listening
        showsControls = false
        Haptics.recordingPress()

        voiceObservationTask?.cancel()
        voiceObservationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.reflectionRecorder.start()
            while !Task.isCancelled, self.reflectionGeneration == generation {
                self.syncRecorderState(into: model, generation: generation)
                if self.shouldFinishObservation() { break }
                try? await Task.sleep(for: .milliseconds(60))
            }
            if self.reflectionGeneration == generation {
                self.liveAudioLevel = 0
            }
        }
    }

    private func stopVoiceAndMoveToDrawer(requestKeyboard: Bool) {
        guard let model = reflectionSession else {
            reflectionMode = .hidden
            return
        }
        reflectionMode = .drawer
        reflectionDrawerDetent = .compact35
        reflectionFocusRequested = requestKeyboard
        reflectionEchoText = ""
        liveAudioLevel = 0

        if reflectionRecorder.isRecording {
            isAwaitingVoiceFinal = true
            reflectionRecorder.stop()
        } else {
            isAwaitingVoiceFinal = false
            Task { @MainActor [weak self] in
                guard let self, self.reflectionSession === model else { return }
                await model.refreshPolish()
                if !requestKeyboard {
                    await model.optimizeAfterVoiceTake()
                }
            }
        }
    }

    private func syncRecorderState(into model: SessionReflectionModel, generation: UInt64) {
        let phase = reflectionRecorder.state.phase
        let rawTranscript = reflectionRecorder.latestTranscript
        let isActive = phase == .requestingPermission || phase == .recording || phase == .stopping
        model.setVoiceRecording(isActive)
        liveAudioLevel = phase == .recording ? reflectionRecorder.currentAudioLevel : 0

        if !rawTranscript.isEmpty {
            let prefix = voiceTextBeforeTake.trimmingCharacters(in: .whitespacesAndNewlines)
            model.text = [prefix, rawTranscript].filter { !$0.isEmpty }.joined(separator: "\n\n")
            model.markVoiceTranscript()
            reflectionEchoText = Self.echoTail(from: rawTranscript)
        }
        if reflectionRecorder.saveAudio, !reflectionRecorder.draftAudioURLs.isEmpty {
            model.audioDraftURLs = reflectionRecorder.draftAudioURLs
        }

        switch phase {
        case .transcriptReady:
            if !userRequestedVoiceStop,
               reflectionMode == .listening,
               voiceAutoContinueCount < 4 {
                guard !isAutoContinuingVoice else { return }
                isAutoContinuingVoice = true
                // Seamless segment continuation for long边翻边说 sessions (PRD §21.16).
                voiceAutoContinueCount += 1
                voiceTextBeforeTake = model.draft.originalText
                voiceAudioDraftsBeforeTake = model.audioDraftURLs
                let configuration = speechConfiguration(for: model)
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(250))
                    guard let self else { return }
                    guard self.reflectionGeneration == generation,
                          !self.userRequestedVoiceStop,
                          self.reflectionMode == .listening else {
                        self.isAutoContinuingVoice = false
                        return
                    }
                    self.reflectionRecorder.recognitionConfiguration = configuration
                    await self.reflectionRecorder.start()
                    if self.reflectionRecorder.state.phase != .transcriptReady {
                        self.isAutoContinuingVoice = false
                    }
                }
                return
            }
            isAutoContinuingVoice = false
            if isAwaitingVoiceFinal || reflectionMode == .drawer {
                isAwaitingVoiceFinal = false
                let shouldOptimize = !reflectionFocusRequested
                Task { @MainActor [weak self] in
                    guard let self, self.reflectionSession === model else { return }
                    await model.refreshPolish()
                    if shouldOptimize {
                        await model.optimizeAfterVoiceTake()
                    }
                }
            }
        case .failed:
            reflectionStatusNotice = reflectionRecorder.state.failureMessage
            isAwaitingVoiceFinal = false
            if reflectionMode == .listening {
                reflectionMode = .drawer
                reflectionDrawerDetent = .compact35
            }
        case .idle, .cancelled:
            if isAwaitingVoiceFinal {
                isAwaitingVoiceFinal = false
                let shouldOptimize = !reflectionFocusRequested
                Task { @MainActor [weak self] in
                    guard let self, self.reflectionSession === model else { return }
                    await model.refreshPolish()
                    if shouldOptimize {
                        await model.optimizeAfterVoiceTake()
                    }
                }
            }
        case .requestingPermission, .recording, .stopping:
            isAutoContinuingVoice = false
            break
        }
    }

    private func shouldFinishObservation() -> Bool {
        let phase = reflectionRecorder.state.phase
        if reflectionMode == .listening && userRequestedVoiceStop == false {
            return false
        }
        return !isAwaitingVoiceFinal
            && (phase == .idle || phase == .transcriptReady || phase == .cancelled || phase == .failed)
    }

    private static func echoTail(from text: String, maxCharacters: Int = 24) -> String {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\n", with: " ")
        guard cleaned.count > maxCharacters else { return cleaned }
        return String(cleaned.suffix(maxCharacters))
    }

    /// The reader left the screen — background, another tab, a dismiss. Bank
    /// the foreground time so the session stops growing while it is away. Only
    /// the X button ends a session; leaving is a pause.
    func pauseReadingSession(at now: Date = Date()) async {
        guard let session = activeSession, session.endedAt == nil else { return }
        if let paused = try? await sessions.pause(id: session.id, at: now) {
            activeSession = paused
        }
    }

    /// Back in the reader: the clock restarts here, not where it stopped.
    func resumeReadingSession(at now: Date = Date()) async {
        guard let session = activeSession else { return }
        guard session.endedAt == nil else {
            // The previous sitting was closed with the X button. This is a new
            // one; dropping the ended session lets the next location change
            // start a fresh one instead of silently reading untimed.
            activeSession = nil
            return
        }
        if let resumed = try? await sessions.resume(id: session.id, at: now) {
            activeSession = resumed
        }
    }

    private func startSessionIfNeeded(at locator: BookLocator) async {
        guard activeSession == nil else { return }
        do {
            activeSession = try await sessions.start(bookID: book.id, at: locator)
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }
    private func reloadAnnotations(after error: Error) async {
        do {
            textAnnotations = try await textAnnotationRepository.annotations(for: book.id)
            refreshAnnotationProjections()
        } catch {}
        errorMessage = error.localizedDescription
    }
    private func chapter(for locator: BookLocator) -> ReaderChapter? {
        let resource = locator.href.split(separator: "#", maxSplits: 1).first.map(String.init) ?? locator.href
        let candidates = chapters.filter { chapter in
            (chapter.href.split(separator: "#", maxSplits: 1).first.map(String.init) ?? chapter.href) == resource
        }
        guard !candidates.isEmpty else { return nil }
        if locator.href.contains("#"), let exact = candidates.first(where: { $0.href == locator.href }) {
            return exact
        }
        if let progression = locator.progression {
            let positioned = candidates.compactMap { chapter in chapter.progression.map { (chapter, $0) } }
            if let closest = positioned.filter({ $0.1 <= progression }).max(by: { $0.1 < $1.1 }) {
                return closest.0
            }
        }
        if let currentChapterID, let current = candidates.first(where: { $0.id == currentChapterID }) {
            return current
        }
        return candidates.first
    }
}

struct ReaderChapter: Identifiable, Hashable {
    let id: String
    let title: String
    let depth: Int
    let href: String
    let locatorJSON: Data
    let progression: Double?
}

extension Note {
    /// Detaches a note from its highlight so it survives as a standalone note.
    var detachedFromHighlight: Note {
        Note(id: id, bookID: bookID, locator: locator, body: body, createdAt: createdAt, updatedAt: updatedAt)
    }

    /// Re-attaches a detached note to a highlight (undo of a deletion).
    func attached(to highlightID: UUID) -> Note {
        Note(id: id, bookID: bookID, highlightID: highlightID, locator: locator, body: body, createdAt: createdAt, updatedAt: updatedAt)
    }
}

/// Restrained haptics for annotation moments only (PRD 10.4); page turns and
/// ordinary reading never vibrate. The vocabulary itself lives in Haptics.
@MainActor
private enum AnnotationHaptics {
    static func highlightCreated() {
        Haptics.highlightCreated()
    }

    static func annotationDeleted() {
        Haptics.annotationDeleted()
    }
}
