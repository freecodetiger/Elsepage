import Foundation
import LibraryCore
import ReaderCore
import ReadingSessionCore

/// One turn from an ephemeral reader-help Q&A being promoted into a persisted
/// `Reflection` conversation with strict `user` / `agent` provenance (PRD P2 / P9).
public struct HelpThoughtTurn: Hashable, Sendable {
    public enum Role: Hashable, Sendable {
        case user
        case agent
    }

    public let role: Role
    public let content: String

    public init(role: Role, content: String) {
        self.role = role
        self.content = content
    }
}

public struct HelpThoughtDraft: Hashable, Sendable {
    public let id: ReflectionID
    public let bookID: BookID
    public let sessionID: ReadingSessionID?
    public let locator: BookLocator
    public let selectedExcerpt: String
    public let turns: [HelpThoughtTurn]
    public let linkedHighlightIDs: [UUID]
    public let createdAt: Date

    public init(
        id: ReflectionID = ReflectionID(),
        bookID: BookID,
        sessionID: ReadingSessionID?,
        locator: BookLocator,
        selectedExcerpt: String = "",
        turns: [HelpThoughtTurn],
        linkedHighlightIDs: [UUID] = [],
        createdAt: Date = Date()
    ) {
        self.id = id
        self.bookID = bookID
        self.sessionID = sessionID
        self.locator = locator
        self.selectedExcerpt = selectedExcerpt
        self.turns = turns
        self.linkedHighlightIDs = linkedHighlightIDs
        self.createdAt = createdAt
    }
}

public enum HelpThoughtSubmissionError: Error, Equatable, Sendable {
    case emptyThread
}

/// Promotes a temporary "问 AI" thread into a first-class `Reflection` without
/// ever stuffing AI prose into `Reflection.originalText`.
///
/// The first user question (+ optional quoted passage) becomes the root
/// user-owned `Reflection`. Every subsequent turn is stored in
/// `reflectionMessages` with its exact `author` / `source` provenance, so:
/// - the Thoughts archive renders the AI explanation in the Agent card;
/// - `ReaderAgent.respond(to:)` sees an existing reply and never double-replies;
/// - `BrainProjectionService` never mistakes AI prose for user beliefs.
public struct HelpThoughtSubmissionService: Sendable {
    private let repository: any ReflectionRepository

    public init(repository: any ReflectionRepository) {
        self.repository = repository
    }

    @discardableResult
    public func submit(_ draft: HelpThoughtDraft) async throws -> Reflection {
        let cleanedTurns = draft.turns.compactMap { turn -> HelpThoughtTurn? in
            let text = turn.content.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : HelpThoughtTurn(role: turn.role, content: text)
        }
        guard !cleanedTurns.isEmpty else {
            throw HelpThoughtSubmissionError.emptyThread
        }

        let excerpt = draft.selectedExcerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        let firstUserIndex = cleanedTurns.firstIndex(where: { $0.role == .user })
        let rootText: String
        let remainingTurns: [HelpThoughtTurn]

        if let firstUserIndex {
            let question = cleanedTurns[firstUserIndex].content
            rootText = excerpt.isEmpty ? question : "「\(excerpt)」\n\n\(question)"
            remainingTurns = Array(cleanedTurns[(firstUserIndex + 1)...])
        } else {
            // Fallback if a thread somehow has only an agent turn: still keep
            // the quoted passage as root rather than putting AI text there.
            guard !excerpt.isEmpty else {
                throw HelpThoughtSubmissionError.emptyThread
            }
            rootText = "「\(excerpt)」"
            remainingTurns = cleanedTurns
        }

        let reflection = Reflection(
            id: draft.id,
            bookID: draft.bookID,
            sessionID: draft.sessionID,
            originalText: rootText,
            inputKind: .text,
            createdAt: draft.createdAt
        )

        var evidence = [try ReflectionEvidence(
            reflectionID: reflection.id,
            sourceType: .bookLocator,
            locator: draft.locator,
            createdAt: draft.createdAt
        )]
        if let sessionID = draft.sessionID {
            evidence.append(try ReflectionEvidence(
                reflectionID: reflection.id,
                sourceType: .readingSession,
                sourceID: sessionID.description,
                createdAt: draft.createdAt.addingTimeInterval(0.001)
            ))
        }

        try await repository.insert(
            reflection,
            linkedHighlightIDs: draft.linkedHighlightIDs,
            evidence: evidence
        )

        for (offset, turn) in remainingTurns.enumerated() {
            let timestamp = draft.createdAt.addingTimeInterval(Double(offset + 2) * 0.001)
            let message = try ReflectionMessage(
                reflectionID: reflection.id,
                author: turn.role == .user ? .user : .agent,
                source: turn.role == .user ? .userInput : .agentGenerated,
                content: turn.content,
                createdAt: timestamp
            )
            try await repository.appendMessage(message)
        }

        return reflection
    }
}
