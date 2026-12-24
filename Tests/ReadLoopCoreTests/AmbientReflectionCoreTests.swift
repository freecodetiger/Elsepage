import AgentRuntime
import Foundation
import LibraryCore
import Persistence
import ReaderAgent
import ReaderCore
import ReadingSessionCore
import ReflectionCore
import SpeechCore
import Testing

private func makeLocator(href: String, progression: Double, total: Double? = nil, highlight: String? = nil) throws -> BookLocator {
    var payload: [String: Any] = [
        "href": href,
        "type": "application/xhtml+xml",
        "locations": [
            "progression": progression,
            "totalProgression": total ?? progression,
        ],
    ]
    if let highlight {
        payload["text"] = ["highlight": highlight]
    }
    let json = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
    return try BookLocator(
        json: json,
        href: href,
        progression: progression,
        totalProgression: total ?? progression,
        textHighlight: highlight
    )
}

@Test func anchorCollectorKeepsSingleAnchorWhenUserStaysOrFlipsQuickly() throws {
    let start = Date(timeIntervalSince1970: 1_000)
    let primary = try makeLocator(href: "ch1.xhtml", progression: 0.20, total: 0.20)
    var collector = ReflectionAnchorCollector(primary: primary, startedAt: start)

    // Small same-page jitter merges with primary.
    collector.recordNavigation(to: try makeLocator(href: "ch1.xhtml", progression: 0.21, total: 0.21), at: start.addingTimeInterval(5))
    // Rapidly flipping across pages (0.5s each) must not pollute visited anchors.
    for page in 1...30 {
        let p = Double(page) / 100.0
        collector.recordNavigation(
            to: try makeLocator(href: "ch2.xhtml", progression: p, total: 0.30 + p),
            at: start.addingTimeInterval(5 + Double(page) * 0.5)
        )
    }

    let snapshot = collector.finalize(at: start.addingTimeInterval(21))
    #expect(snapshot.primary == primary)
    #expect(snapshot.visited.isEmpty)
    #expect(!snapshot.isMultiAnchor)
}

@Test func anchorCollectorFiltersByDwellMergesNearbyAndCapsAtFour() throws {
    let t0 = Date(timeIntervalSince1970: 2_000)
    let primary = try makeLocator(href: "ch1.xhtml", progression: 0.10, total: 0.10)
    var collector = ReflectionAnchorCollector(primary: primary, startedAt: t0)

    // Stop 1 (3s)
    let a = try makeLocator(href: "ch2.xhtml", progression: 0.10, total: 0.20)
    collector.recordNavigation(to: a, at: t0.addingTimeInterval(1))
    // Nearby scroll within 0.015 merges into Stop 1 (+3s => 6s total).
    collector.recordNavigation(to: try makeLocator(href: "ch2.xhtml", progression: 0.11, total: 0.21), at: t0.addingTimeInterval(4))
    // Stop 2 (4s)
    let b = try makeLocator(href: "ch3.xhtml", progression: 0.20, total: 0.30)
    collector.recordNavigation(to: b, at: t0.addingTimeInterval(7))
    // Stop 3 (5s)
    let c = try makeLocator(href: "ch4.xhtml", progression: 0.30, total: 0.40)
    collector.recordNavigation(to: c, at: t0.addingTimeInterval(11))
    // Stop 4 (8s)
    let d = try makeLocator(href: "ch5.xhtml", progression: 0.40, total: 0.50)
    collector.recordNavigation(to: d, at: t0.addingTimeInterval(16))
    // Stop 5 (10s)
    let e = try makeLocator(href: "ch6.xhtml", progression: 0.50, total: 0.60)
    collector.recordNavigation(to: e, at: t0.addingTimeInterval(24))
    // Short peek (1s) ignored
    collector.recordNavigation(to: try makeLocator(href: "ch7.xhtml", progression: 0.60, total: 0.70), at: t0.addingTimeInterval(34))

    let preview = collector.currentSnapshot(at: t0.addingTimeInterval(35))
    #expect(preview.visited.count == 4)
    #expect(preview.isMultiAnchor)
    // Top 4 by dwell: e(10s), d(8s), a(6s), c(5s); b(4s) dropped.
    #expect(preview.visited == [e, d, a, c])
}

@Test func anchorCollectorPromotesHighlightNearPrimaryAndKeepsRemoteHighlight() throws {
    let t0 = Date(timeIntervalSince1970: 3_000)
    let primary = try makeLocator(href: "ch1.xhtml", progression: 0.20)
    let exactNear = try makeLocator(href: "ch1.xhtml", progression: 0.205, highlight: "差序格局")
    let remote = try makeLocator(href: "ch3.xhtml", progression: 0.50, highlight: "礼治秩序")

    var collector = ReflectionAnchorCollector(primary: primary, startedAt: t0, isExactSelection: false)
    collector.recordHighlight(locator: exactNear, at: t0.addingTimeInterval(0.2))
    collector.recordHighlight(locator: remote, at: t0.addingTimeInterval(0.5))

    let snapshot = collector.finalize(at: t0.addingTimeInterval(1.0))
    #expect(snapshot.primary == exactNear)
    #expect(snapshot.visited == [remote])
}

@Test func drawerLayoutKeyboardMatchesPRDVisibilityRatiosAndSmallScreenClamp() {
    // Standard iPhone 15/16 usable height (~793pt), keyboard above home indicator (~302pt).
    let std = ReflectionDrawerLayout(containerHeight: 793, keyboardHeight: 302)
    #expect(std.allowedDetents == [.compact35, .peek90, .full100])
    #expect(std.normalizedDetent(for: .collapsed) == .compact35)
    #expect(std.normalizedDetent(for: .half55) == .compact35)
    #expect(std.normalizedDetent(for: .peek90) == .peek90)
    #expect(std.normalizedDetent(for: .full100) == .full100)

    let defaultReaderRatio = std.visibleReaderHeight(for: .compact35) / std.containerHeight
    #expect(defaultReaderRatio >= 0.30 && defaultReaderRatio <= 0.40)

    let peekReaderRatio = std.visibleReaderHeight(for: .peek90) / std.containerHeight
    #expect(abs(peekReaderRatio - 0.10) < 0.01)

    #expect(std.visibleReaderHeight(for: .full100) == 0)

    // Small iPhone SE (647pt usable, 291pt keyboard): never crushes panel below usable min.
    let se = ReflectionDrawerLayout(containerHeight: 647, keyboardHeight: 291)
    #expect(se.panelHeight(for: .compact35) >= se.minKeyboardPanelHeight)
    #expect(se.panelHeight(for: .full100) == se.spaceAboveKeyboard)
}

@Test func drawerLayoutSnappingAndMechanicalTickHysteresis() {
    let layout = ReflectionDrawerLayout(containerHeight: 800, keyboardHeight: 0)
    #expect(layout.allowedDetents == ReflectionDrawerDetent.allCases)

    // Slow drag settles at nearest detent.
    #expect(layout.snappedDetent(currentHeight: 430, startDetent: .compact35, predictedEndHeight: 430) == .half55)
    // Strong flick advances at most one detent step.
    #expect(layout.snappedDetent(currentHeight: 300, startDetent: .compact35, predictedEndHeight: 790) == .half55)

    // Hysteresis prevents jitter chatter at the exact midpoint (360pt between 280 and 440).
    #expect(layout.crossedTickDetent(forHeight: 362, lastTickDetent: .compact35) == nil)
    #expect(layout.crossedTickDetent(forHeight: 368, lastTickDetent: .compact35) == .half55)

    // Dismissing past collapsed bar without keyboard hides the drawer cleanly.
    #expect(!layout.shouldDismiss(currentHeight: 80, startDetent: .compact35, predictedEndHeight: 80))
    #expect(layout.shouldDismiss(currentHeight: 38, startDetent: .compact35, predictedEndHeight: 38))
    #expect(layout.shouldDismiss(currentHeight: 58, startDetent: .collapsed, predictedEndHeight: 50))
    #expect(layout.shouldDismiss(currentHeight: 110, startDetent: .compact35, predictedEndHeight: -20))

    let withKeyboard = ReflectionDrawerLayout(containerHeight: 800, keyboardHeight: 300)
    #expect(!withKeyboard.shouldDismiss(currentHeight: 0, startDetent: .compact35, predictedEndHeight: -100))
}

@Test func draftStoreSavesIsolatesAndClearsBlankDrafts() throws {
    let suiteName = "readloop.test.drafts.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suiteName))
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let store = ReflectionDraftStore(defaults: defaults)
    let bookA = BookID()
    let bookB = BookID()
    let locator = try makeLocator(href: "ch1.xhtml", progression: 0.42)

    let draftA = PendingReflectionDraft(
        bookID: bookA,
        originalText: "读到这里突然想到信任半径",
        primaryLocator: locator,
        visitedLocators: [try makeLocator(href: "ch2.xhtml", progression: 0.1)],
        inputKind: .voiceTranscript
    )
    store.save(draftA)
    #expect(store.draft(for: bookA) == draftA)
    #expect(store.draft(for: bookB) == nil)
    #expect(store.allDrafts().count == 1)

    // Saving blank content clears the draft automatically.
    let blank = PendingReflectionDraft(bookID: bookA, originalText: "   \n ", primaryLocator: locator)
    store.save(blank)
    #expect(store.draft(for: bookA) == nil)
    #expect(store.allDrafts().isEmpty)
}

#if DEBUG
@Test func reflectionSubmissionsPersistVisitedLocatorsAsOrderedEvidence() async throws {
    let env = try await ReflectionTestEnvironment.make()
    let book = env.book
    let session = env.session
    let primary = try makeLocator(href: "ch1.xhtml", progression: 0.20, highlight: "主锚点")
    let visited1 = try makeLocator(href: "ch2.xhtml", progression: 0.35)
    let visited2 = try makeLocator(href: "ch3.xhtml", progression: 0.60)

    let voiceService = VoiceReflectionSubmissionService(repository: env.reflections)
    let savedVoice = try await voiceService.submit(VoiceReflectionDraft(
        bookID: book.id,
        sessionID: session.id,
        locator: primary,
        additionalLocators: [primary, visited1, visited2],
        editedTranscript: "边翻边想到了后面的规则冲突",
        linkedHighlightIDs: []
    ))

    let voiceEvidence = try await env.reflections.evidence(for: savedVoice.id)
    let voiceLocators = voiceEvidence.filter { $0.sourceType == .bookLocator }.compactMap(\.locator)
    #expect(voiceLocators == [primary, visited1, visited2])

    let textService = TextReflectionSubmissionService(repository: env.reflections)
    let savedText = try await textService.submit(TextReflectionDraft(
        bookID: book.id,
        sessionID: session.id,
        locator: primary,
        additionalLocators: [visited2, primary, visited1],
        originalText: "安静打字时也翻看了前面两处",
        linkedHighlightIDs: []
    ))

    let textEvidence = try await env.reflections.evidence(for: savedText.id)
    let textLocators = textEvidence.filter { $0.sourceType == .bookLocator }.compactMap(\.locator)
    #expect(textLocators == [primary, visited2, visited1])
}

@Test func helpThoughtSeparatesUserQuestionFromAgentReplyAndSkipsReReply() async throws {
    let env = try await ReflectionTestEnvironment.make()
    let service = HelpThoughtSubmissionService(repository: env.reflections)
    let saved = try await service.submit(HelpThoughtDraft(
        bookID: env.book.id,
        sessionID: env.session.id,
        locator: env.locator,
        selectedExcerpt: "每个人都是他社会影响所推出去的圈子的中心。",
        turns: [
            .init(role: .user, content: "这句话和现代职场关系有什么区别？"),
            .init(role: .agent, content: "现代职场名义上强调契约和边界，但实际仍常以信任半径分层。"),
            .init(role: .user, content: "那规则应该怎么跨圈子生效？"),
            .init(role: .agent, content: "通常需要可公开核验的第三方程序来减少对熟人信用的依赖。"),
        ]
    ))

    #expect(!saved.originalText.contains("AI："))
    #expect(!saved.originalText.contains("现代职场名义上强调契约"))
    #expect(saved.originalText.contains("每个人都是他社会影响所推出去的圈子的中心。"))
    #expect(saved.originalText.contains("这句话和现代职场关系有什么区别？"))

    let messages = try await env.reflections.messages(for: saved.id)
    #expect(messages.count == 3)
    #expect(messages[0].author == .agent && messages[0].source == .agentGenerated)
    #expect(messages[1].author == .user && messages[1].source == .userInput)
    #expect(messages[2].author == .agent && messages[2].source == .agentGenerated)

    struct ThrowingFactory: ModelClientFactory {
        func makeClient() async throws -> any ModelClient {
            throw NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Should never call model"])
        }
    }
    let agent = ReaderAgent(reflections: env.reflections, models: ThrowingFactory())
    var completedMessage: ReflectionMessage?
    for await event in agent.respond(to: saved.id) {
        if case .completed(let message) = event {
            completedMessage = message
        }
    }
    #expect(completedMessage?.id == messages[2].id)
}
#endif

@Test func audioLevelMeterMapsAndSmoothsSpeechEnvelope() {
    #expect(AudioLevelMeter.normalized(fromLinearRMS: 0) == 0)
    let quiet = AudioLevelMeter.normalized(fromLinearRMS: 0.01)
    let loud = AudioLevelMeter.normalized(fromLinearRMS: 0.25)
    #expect(quiet > 0 && quiet < loud)
    #expect(loud <= 1)

    let rising = AudioLevelMeter.smoothed(previous: 0.2, target: 0.8)
    let falling = AudioLevelMeter.smoothed(previous: 0.8, target: 0.2)
    #expect(rising - 0.2 > 0.8 - falling)
}
