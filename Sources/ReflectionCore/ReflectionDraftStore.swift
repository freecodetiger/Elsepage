import Foundation
import LibraryCore
import ReaderCore
import ReadingSessionCore

/// Lightweight snapshot of an unfinished Reflection saved silently when the
/// user leaves the reader or backgrounds mid-thought (PRD v0.5 F4 / §21.16).
public struct PendingReflectionDraft: Codable, Equatable, Sendable {
    public let bookID: BookID
    public let sessionID: ReadingSessionID?
    public let originalText: String
    public let polishedText: String?
    public let selectedPolished: Bool
    public let primaryLocator: BookLocator
    public let visitedLocators: [BookLocator]
    public let linkedHighlightIDs: [UUID]
    public let highlightTexts: [String]
    public let inputKind: ReflectionInputKind
    /// Draft filenames relative to `AudioFileStore.draftsDirectory`.
    public let audioDraftFileNames: [String]
    public let updatedAt: Date

    public init(
        bookID: BookID,
        sessionID: ReadingSessionID? = nil,
        originalText: String,
        polishedText: String? = nil,
        selectedPolished: Bool = false,
        primaryLocator: BookLocator,
        visitedLocators: [BookLocator] = [],
        linkedHighlightIDs: [UUID] = [],
        highlightTexts: [String] = [],
        inputKind: ReflectionInputKind = .text,
        audioDraftFileNames: [String] = [],
        updatedAt: Date = Date()
    ) {
        self.bookID = bookID
        self.sessionID = sessionID
        self.originalText = originalText
        self.polishedText = polishedText
        self.selectedPolished = selectedPolished
        self.primaryLocator = primaryLocator
        self.visitedLocators = visitedLocators
        self.linkedHighlightIDs = linkedHighlightIDs
        self.highlightTexts = highlightTexts
        self.inputKind = inputKind
        self.audioDraftFileNames = audioDraftFileNames
        self.updatedAt = updatedAt
    }

    public var hasContent: Bool {
        !originalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !audioDraftFileNames.isEmpty
    }

    public var previewText: String {
        let trimmed = (selectedPolished ? (polishedText ?? originalText) : originalText)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed
    }
}

/// Persists unsaved per-book reflection drafts locally without requiring a DB
/// schema migration or interrupting reader dismissal.
public struct ReflectionDraftStore: @unchecked Sendable {
    public static let storageKey = "reflection.pendingDraftsByBookID"
    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func save(_ draft: PendingReflectionDraft) {
        guard draft.hasContent else {
            clear(bookID: draft.bookID)
            return
        }
        var map = loadMap()
        map[draft.bookID.description] = draft
        persist(map)
    }

    public func draft(for bookID: BookID) -> PendingReflectionDraft? {
        loadMap()[bookID.description]
    }

    public func clear(bookID: BookID) {
        var map = loadMap()
        guard map.removeValue(forKey: bookID.description) != nil else { return }
        persist(map)
    }

    public func allDrafts() -> [PendingReflectionDraft] {
        loadMap().values.sorted { $0.updatedAt > $1.updatedAt }
    }

    private func loadMap() -> [String: PendingReflectionDraft] {
        guard let data = defaults.data(forKey: Self.storageKey) else { return [:] }
        return (try? JSONDecoder().decode([String: PendingReflectionDraft].self, from: data)) ?? [:]
    }

    private func persist(_ map: [String: PendingReflectionDraft]) {
        guard !map.isEmpty else {
            defaults.removeObject(forKey: Self.storageKey)
            return
        }
        if let data = try? JSONEncoder().encode(map) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
