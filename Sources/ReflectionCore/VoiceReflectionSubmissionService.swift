import Foundation
import LibraryCore
import ReaderCore
import ReadingSessionCore

public struct VoiceReflectionDraft: Hashable, Sendable {
    public let id: ReflectionID
    public let bookID: BookID
    public let sessionID: ReadingSessionID?
    public let locator: BookLocator
    /// Optional dwell-filtered secondary locations visited during reflection (PRD v0.5 F3 / §21.16).
    public let additionalLocators: [BookLocator]
    public let editedTranscript: String
    /// Optional raw audio file name (relative to the Reflections directory). Nil when the
    /// user chose not to save audio (PRD "可选").
    public let audioFileName: String?
    /// Optional AI-polished version shown in place of the raw transcript.
    public let polishedText: String?
    public let linkedHighlightIDs: [UUID]
    public let createdAt: Date

    public init(
        id: ReflectionID = ReflectionID(), bookID: BookID, sessionID: ReadingSessionID?,
        locator: BookLocator, additionalLocators: [BookLocator] = [], editedTranscript: String, audioFileName: String? = nil,
        polishedText: String? = nil, linkedHighlightIDs: [UUID] = [], createdAt: Date = Date()
    ) {
        self.id = id
        self.bookID = bookID
        self.sessionID = sessionID
        self.locator = locator
        self.additionalLocators = additionalLocators
        self.editedTranscript = editedTranscript
        self.audioFileName = audioFileName
        self.polishedText = polishedText
        self.linkedHighlightIDs = linkedHighlightIDs
        self.createdAt = createdAt
    }
}

/// Persists the user-reviewed transcript as source data. Agent work is deliberately out of scope.
public struct VoiceReflectionSubmissionService: Sendable {
    private let repository: any ReflectionRepository

    public init(repository: any ReflectionRepository) { self.repository = repository }

    @discardableResult
    public func submit(_ draft: VoiceReflectionDraft) async throws -> Reflection {
        guard !draft.editedTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw VoiceReflectionSubmissionError.emptyTranscript
        }
        if let existing = try await repository.reflection(id: draft.id) {
            guard existing.bookID == draft.bookID,
                  existing.sessionID == draft.sessionID,
                  existing.originalText == draft.editedTranscript,
                  existing.inputKind == .voiceTranscript,
                  existing.audioFileName == draft.audioFileName,
                  existing.polishedText == draft.polishedText else {
                throw VoiceReflectionSubmissionError.conflictingRetry
            }
            return existing
        }

        let reflection = Reflection(
            id: draft.id, bookID: draft.bookID, sessionID: draft.sessionID,
            originalText: draft.editedTranscript, inputKind: .voiceTranscript,
            audioFileName: draft.audioFileName, polishedText: draft.polishedText, createdAt: draft.createdAt
        )
        var evidence = [try ReflectionEvidence(
            reflectionID: reflection.id,
            sourceType: .bookLocator,
            locator: draft.locator,
            createdAt: draft.createdAt
        )]
        for (offset, extraLocator) in draft.additionalLocators.enumerated()
        where !extraLocator.identifiesSameAnchor(as: draft.locator) {
            evidence.append(try ReflectionEvidence(
                reflectionID: reflection.id,
                sourceType: .bookLocator,
                locator: extraLocator,
                createdAt: draft.createdAt.addingTimeInterval(Double(offset + 1) * 0.001)
            ))
        }
        if let sessionID = draft.sessionID {
            evidence.append(try ReflectionEvidence(
                reflectionID: reflection.id,
                sourceType: .readingSession,
                sourceID: sessionID.description,
                createdAt: draft.createdAt.addingTimeInterval(Double(draft.additionalLocators.count + 1) * 0.001)
            ))
        }
        try await repository.insert(reflection, linkedHighlightIDs: draft.linkedHighlightIDs, evidence: evidence)
        return reflection
    }
}

public enum VoiceReflectionSubmissionError: Error, Equatable, Sendable {
    case emptyTranscript
    case conflictingRetry
}
