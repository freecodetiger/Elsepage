import AchievementCore
import AppInfrastructure
import AgentRuntime
import LibraryCore
import Observation
import ReaderCore
import ReaderAgent
import ReadingSessionCore
import ReflectionCore
import SpeechCore
import SwiftUI
import UIKit

/// Keeps UIKit's live editing buffer authoritative while a keyboard is active.
/// This prevents a stale SwiftUI model value from restoring text that a
/// third-party keyboard cleared without emitting an intermediate change event.
struct ReflectionTextSynchronization {
    private(set) var isEditing = false
    private var lastCommittedText: String

    init(initialText: String) {
        lastCommittedText = initialText
    }

    mutating func editingBegan() {
        isEditing = true
    }

    @discardableResult
    mutating func userTextDidChange(_ uiText: String, hasMarkedText: Bool) -> String? {
        guard !hasMarkedText else { return nil }
        lastCommittedText = uiText
        return uiText
    }

    mutating func editingEnded(uiText: String) -> String {
        isEditing = false
        lastCommittedText = uiText
        return uiText
    }

    mutating func modelTextToApply(
        modelText: String,
        uiText: String,
        hasMarkedText: Bool
    ) -> String? {
        guard !hasMarkedText, modelText != uiText else { return nil }
        if !isEditing {
            lastCommittedText = modelText
            return modelText
        }
        // While editing, only accept a genuine external model update when the
        // UIKit buffer still equals the last value it reported. If they differ,
        // UIKit has newer text (for example a silent third-party keyboard clear).
        guard uiText == lastCommittedText, modelText != lastCommittedText else { return nil }
        lastCommittedText = modelText
        return modelText
    }
}

enum ReflectionComposerPolicy {
    static let minimumEditorHeight: CGFloat = 44

    static func naturalHeight(_ proposed: CGFloat, minimum: CGFloat = minimumEditorHeight) -> CGFloat {
        max(proposed, minimum)
    }

    static func canSend(text: String, isRecording: Bool, isResponding: Bool, hasMarkedText: Bool) -> Bool {
        !isRecording && !isResponding && !hasMarkedText
            && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

enum ReflectionTextPresentationPolicy {
    static func showsPlaceholder(text: String, hasMarkedText: Bool) -> Bool {
        text.isEmpty && !hasMarkedText
    }
}

struct PendingReflectionMessage: Identifiable, Equatable {
    enum DeliveryState: Equatable {
        case sending
        case failed
    }

    let id: UUID
    let content: String
    var audioFileName: String?
    var audioDraftURLs: [URL]
    var deliveryState: DeliveryState

    init(
        id: UUID,
        content: String,
        audioFileName: String? = nil,
        audioDraftURLs: [URL] = [],
        deliveryState: DeliveryState
    ) {
        self.id = id
        self.content = content
        self.audioFileName = audioFileName
        self.audioDraftURLs = audioDraftURLs
        self.deliveryState = deliveryState
    }
}

struct ReflectionTextEditor: View {
    @Binding var text: String
    let placeholder: String
    var isEditable = true
    var minimumHeight: CGFloat = 88
    var focus: Binding<Bool>?
    var markedText: Binding<Bool>?
    var onHeightChange: (CGFloat) -> Void = { _ in }
    @State private var measuredHeight: CGFloat = 0
    @State private var localMarkedText = false

    var body: some View {
        ReflectionUIKitTextView(
            text: $text,
            placeholder: placeholder,
            isEditable: isEditable,
            isFocused: focus ?? .constant(false),
            managesFocus: focus != nil,
            hasMarkedText: markedText ?? $localMarkedText,
            measuredHeight: $measuredHeight,
            minimumHeight: minimumHeight
        )
        .frame(maxWidth: .infinity)
        .frame(height: measuredHeight == 0 ? minimumHeight : measuredHeight)
        .onChange(of: measuredHeight) { _, height in onHeightChange(height) }
    }
}

private final class ReflectionUITextView: UITextView {
    private var perfTouchAt: TimeInterval?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if Perf.shared.isEnabled {
            perfTouchAt = isFirstResponder ? nil : touches.map(\.timestamp).min()
            Perf.shared.event("input.touchDelivered focused=\(isFirstResponder)")
            Perf.shared.noteScrollChain(of: self)
            Perf.shared.probeMainQueue()
        }
        super.touchesBegan(touches, with: event)
    }

    override func becomeFirstResponder() -> Bool {
        Perf.shared.event("input.becomeFirstResponder.begin")
        Perf.shared.probeMainQueue()
        let accepted = Perf.shared.timed(.responderAcquire) { super.becomeFirstResponder() }
        Perf.shared.event("input.becomeFirstResponder.end accepted=\(accepted)")
        return accepted
    }

    func noteEditingBegan() {
        guard Perf.shared.isEnabled else { return }
        defer { perfTouchAt = nil }
        if let began = perfTouchAt {
            let elapsed = ProcessInfo.processInfo.systemUptime - began
            if elapsed >= 0, elapsed < 3 {
                Perf.shared.record(.inputTouchToEditing, ms: elapsed * 1000)
            }
        }
        Perf.shared.event("input.editingDelegate.begin")
    }

    private let placeholderLabel = UILabel()
    private var lastLayoutWidth: CGFloat = 0
    var onWidthChanged: (() -> Void)?

    var placeholder = "" {
        didSet { placeholderLabel.text = placeholder }
    }

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        placeholderLabel.font = ReflectionEditorTypography.font()
        placeholderLabel.textColor = ReflectionEditorTypography.inkColor(ElsepagePalette.contentTertiary)
        placeholderLabel.adjustsFontForContentSizeCategory = true
        placeholderLabel.numberOfLines = 0
        placeholderLabel.isAccessibilityElement = false
        addSubview(placeholderLabel)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let x = textContainerInset.left + textContainer.lineFragmentPadding
        let y = textContainerInset.top
        let width = max(0, bounds.width - x - textContainerInset.right - textContainer.lineFragmentPadding)
        let placeholderSize = placeholderLabel.sizeThatFits(.init(width: width, height: .greatestFiniteMagnitude))
        placeholderLabel.frame = .init(x: x, y: y, width: width, height: placeholderSize.height)
        if bounds.width > 0, bounds.width != lastLayoutWidth {
            lastLayoutWidth = bounds.width
            onWidthChanged?()
        }
    }

    func setPlaceholderVisible(_ visible: Bool) {
        placeholderLabel.isHidden = !visible
    }

    func applyPlainText(_ value: String) {
        let selection = selectedRange
        let attributes = ReflectionEditorTypography.attributes()
        attributedText = NSAttributedString(string: value, attributes: attributes)
        typingAttributes = attributes
        if selection.location <= attributedText.length {
            selectedRange = selection
        }
    }
}

/// Private Study writing surface: user reflections are written in LXGW WenKai
/// at 16.5pt with 1.65× leading, scaled with Dynamic Type.
private enum ReflectionEditorTypography {
    static let fontName = "LXGWWenKaiLite-Regular"
    static let baseSize: CGFloat = 16.5
    static let lineSpacing: CGFloat = 8

    static func font() -> UIFont {
        let base = UIFont(name: fontName, size: baseSize) ?? UIFont.preferredFont(forTextStyle: .body)
        return UIFontMetrics(forTextStyle: .body).scaledFont(for: base)
    }

    static func inkColor(_ pair: ElsepagePalette.ThemePair) -> UIColor {
        UIColor { traits in
            let resolved = pair.resolve(dark: traits.userInterfaceStyle == .dark)
            return UIColor(red: resolved.red, green: resolved.green, blue: resolved.blue, alpha: 1)
        }
    }

    static func attributes() -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing
        return [
            .font: font(),
            .paragraphStyle: paragraph,
            .foregroundColor: inkColor(ElsepagePalette.contentPrimary),
        ]
    }
}

private struct ReflectionUIKitTextView: UIViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let isEditable: Bool
    @Binding var isFocused: Bool
    let managesFocus: Bool
    @Binding var hasMarkedText: Bool
    @Binding var measuredHeight: CGFloat
    let minimumHeight: CGFloat

    func makeCoordinator() -> Coordinator {
        Coordinator(
            text: $text, isFocused: $isFocused, measuredHeight: $measuredHeight,
            hasMarkedText: $hasMarkedText,
            initialText: text, minimumHeight: minimumHeight
        )
    }

    func makeUIView(context: Context) -> ReflectionUITextView {
        let view = ReflectionUITextView()
        view.delegate = context.coordinator
        view.backgroundColor = .clear
        view.font = ReflectionEditorTypography.font()
        view.adjustsFontForContentSizeCategory = true
        view.textColor = ReflectionEditorTypography.inkColor(ElsepagePalette.contentPrimary)
        view.typingAttributes = ReflectionEditorTypography.attributes()
        view.textContainerInset = .init(top: 8, left: 0, bottom: 8, right: 0)
        view.textContainer.lineFragmentPadding = 5
        view.textContainer.widthTracksTextView = true
        view.textContainer.lineBreakMode = .byWordWrapping
        view.textContainer.maximumNumberOfLines = 0
        view.isScrollEnabled = false
        view.alwaysBounceVertical = false
        view.showsVerticalScrollIndicator = false
        view.alwaysBounceHorizontal = false
        view.showsHorizontalScrollIndicator = false
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.applyPlainText(text)
        view.placeholder = placeholder
        view.isEditable = isEditable
        view.onWidthChanged = { [weak coordinator = context.coordinator, weak view] in
            guard let coordinator, let view else { return }
            coordinator.updateHeight(of: view, minimum: minimumHeight)
        }
        context.coordinator.updatePresentation(of: view, reportsMarkedText: false)
        context.coordinator.minimumHeight = minimumHeight
        context.coordinator.updateHeight(of: view, minimum: minimumHeight)
        return view
    }

    func updateUIView(_ view: ReflectionUITextView, context: Context) {
        if !isEditable, view.isFirstResponder {
            view.resignFirstResponder()
        }
        view.isEditable = isEditable
        view.placeholder = placeholder
        if managesFocus {
            if isFocused, !view.isFirstResponder, isEditable { view.becomeFirstResponder() }
            if !isFocused, view.isFirstResponder { view.resignFirstResponder() }
        }
        if let modelText = context.coordinator.synchronization.modelTextToApply(
            modelText: text,
            uiText: view.text,
            hasMarkedText: view.markedTextRange != nil
        ) {
            view.applyPlainText(modelText)
        }
        context.coordinator.updatePresentation(of: view, reportsMarkedText: false)
        context.coordinator.updateHeight(of: view, minimum: minimumHeight)
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        private let text: Binding<String>
        private let isFocused: Binding<Bool>
        private let measuredHeight: Binding<CGFloat>
        private let hasMarkedText: Binding<Bool>
        var synchronization: ReflectionTextSynchronization
        var minimumHeight: CGFloat
        private var measurementGeneration: UInt64 = 0

        init(
            text: Binding<String>, isFocused: Binding<Bool>, measuredHeight: Binding<CGFloat>,
            hasMarkedText: Binding<Bool>,
            initialText: String, minimumHeight: CGFloat
        ) {
            self.text = text
            self.isFocused = isFocused
            self.measuredHeight = measuredHeight
            self.hasMarkedText = hasMarkedText
            self.minimumHeight = minimumHeight
            synchronization = .init(initialText: initialText)
        }

        func textViewDidBeginEditing(_ textView: UITextView) {
            (textView as? ReflectionUITextView)?.noteEditingBegan()
            synchronization.editingBegan()
            if !isFocused.wrappedValue { isFocused.wrappedValue = true }
            updatePresentation(of: textView)
        }

        func textViewDidChange(_ textView: UITextView) {
            if let current = synchronization.userTextDidChange(
                textView.text,
                hasMarkedText: textView.markedTextRange != nil
            ), text.wrappedValue != current {
                text.wrappedValue = current
            }
            updateHeight(of: textView, minimum: minimumHeight)
            updatePresentation(of: textView)
            ensureCaretVisible(in: textView)
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            updatePresentation(of: textView)
            ensureCaretVisible(in: textView)
        }

        func textViewDidEndEditing(_ textView: UITextView) {
            let final = synchronization.editingEnded(uiText: textView.text)
            if text.wrappedValue != final {
                text.wrappedValue = final
            }
            if isFocused.wrappedValue { isFocused.wrappedValue = false }
            updatePresentation(of: textView)
        }

        func updatePresentation(of textView: UITextView, reportsMarkedText: Bool = true) {
            let marked = textView.markedTextRange != nil
            if reportsMarkedText, hasMarkedText.wrappedValue != marked {
                hasMarkedText.wrappedValue = marked
            }
            (textView as? ReflectionUITextView)?.setPlaceholderVisible(
                ReflectionTextPresentationPolicy.showsPlaceholder(
                    text: textView.text,
                    hasMarkedText: marked
                )
            )
        }

        func updateHeight(of textView: UITextView, minimum: CGFloat) {
            guard textView.bounds.width > 0 else { return }
            let proposed = textView.sizeThatFits(.init(width: textView.bounds.width, height: .greatestFiniteMagnitude)).height
            let height = ReflectionComposerPolicy.naturalHeight(proposed, minimum: minimum)
            guard abs(measuredHeight.wrappedValue - height) >= 0.5 else { return }
            let measuredWidth = textView.bounds.width
            let measuredText = textView.text
            measurementGeneration &+= 1
            let generation = measurementGeneration
            let measuredHeight = measuredHeight
            Task { @MainActor [weak self, weak textView] in
                guard let self, let textView,
                      generation == self.measurementGeneration,
                      abs(textView.bounds.width - measuredWidth) < 0.5,
                      textView.text == measuredText else { return }
                if abs(measuredHeight.wrappedValue - height) >= 0.5 {
                    measuredHeight.wrappedValue = height
                }
                self.ensureCaretVisible(in: textView)
            }
        }

        private func ensureCaretVisible(in textView: UITextView) {
            guard textView.isFirstResponder,
                  let selection = textView.selectedTextRange else { return }
            let caret = textView.caretRect(for: selection.end).insetBy(dx: 0, dy: -16)
            Task { @MainActor [weak textView] in
                guard let textView else { return }
                var ancestor = textView.superview
                while let view = ancestor {
                    if let scrollView = view as? UIScrollView {
                        let rect = textView.convert(caret, to: scrollView)
                        scrollView.scrollRectToVisible(rect, animated: true)
                        return
                    }
                    ancestor = view.superview
                }
            }
        }
    }
}

/// FIX-01 (PRD §21.5): counts one user-initiated agent discussion against the
/// reflection's reading session. Backed by `ReadingSessionService` in the app
/// graph; optional so previews and tests can omit it.
typealias AgentDiscussionRecorder = @MainActor (ReadingSessionID) async -> Void

/// Feature-scoped state for the local-first reflection prompt.
/// Construction happens after the caller has ended a `ReadingSession`.
@MainActor @Observable
final class SessionReflectionModel: Identifiable {
    let id = UUID()
    enum SubmissionState: Equatable {
        case editing
        case saving
        case saved
    }

    let book: Book
    let summary: SessionEndingSummary
    var locator: BookLocator
    var additionalLocators: [BookLocator]
    var linkedHighlightIDs: [UUID]
    var highlightTexts: [String]
    private let submission: TextReflectionSubmissionService
    private let voiceSubmission: VoiceReflectionSubmissionService
    private let reflectionRepository: any ReflectionRepository
    private let audioStore = AudioFileStore.live()
    private let readerAgent: ReaderAgent
    private let makePolishService: (@MainActor () async -> TranscriptPolishService?)?
    let achievements: AchievementModel?
    /// Persisted against the session the moment the user's submission opens the
    /// Agent conversation (FIX-01).
    let recordAgentDiscussion: AgentDiscussionRecorder?
    /// Built lazily by `refreshPolish()` whenever the sheet appears, so a provider
    /// configured after launch is picked up on the next reflection sheet.
    private(set) var polishService: TranscriptPolishService?
    private let draftID = ReflectionID()

    private(set) var draft = ReflectionTextDraft()
    var text: String {
        get { draft.selectedText }
        set {
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                // Clearing the whole draft is an explicit reset. A later typed
                // value starts a new original instead of reviving stale voice text.
                draft.clear()
                discardAudioDrafts()
                inputKind = .text
            } else {
                draft.updateSelectedText(newValue)
            }
        }
    }
    /// Final audio file name once a voice Reflection is promoted.
    private(set) var audioFileName: String?
    /// Unsubmitted audio takes owned by the recorder.
    var audioDraftURLs: [URL] = []
    private(set) var audioNotice: String?
    private(set) var isVoiceRecording = false
    private(set) var inputKind: ReflectionInputKind = .text
    private(set) var state: SubmissionState = .editing
    private(set) var reflection: Reflection?
    private(set) var conversation: ReflectionConversationModel?
    var errorMessage: String?

    init(
        book: Book,
        summary: SessionEndingSummary,
        locator: BookLocator,
        additionalLocators: [BookLocator] = [],
        linkedHighlightIDs: [UUID] = [],
        /// The text of this session's highlights. Speech recognition is biased
        /// toward the terms in them, because the Latin words the reader is
        /// looking at are exactly the ones a single-locale recognizer mangles.
        highlightTexts: [String] = [],
        reflectionRepository: any ReflectionRepository,
        readerAgent: ReaderAgent,
        makePolishService: (@MainActor () async -> TranscriptPolishService?)? = nil,
        achievements: AchievementModel? = nil,
        recordAgentDiscussion: AgentDiscussionRecorder? = nil
    ) {
        self.book = book
        self.summary = summary
        self.locator = locator
        self.additionalLocators = additionalLocators
        self.linkedHighlightIDs = linkedHighlightIDs
        self.highlightTexts = highlightTexts
        self.reflectionRepository = reflectionRepository
        self.readerAgent = readerAgent
        self.makePolishService = makePolishService
        self.achievements = achievements
        self.recordAgentDiscussion = recordAgentDiscussion
        submission = TextReflectionSubmissionService(repository: reflectionRepository)
        voiceSubmission = VoiceReflectionSubmissionService(repository: reflectionRepository)
    }

    /// Re-evaluates provider availability so the polish button appears as soon as a
    /// key is configured, not only when the app was launched with one.
    func refreshPolish() async {
        guard let makePolishService else { return }
        polishService = await makePolishService()
    }

    /// A polish button is offered once a provider is configured and there is text.
    var canPolish: Bool {
        polishService != nil
            && !draft.originalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var optimizedText: String? { draft.polishedText }
    var showingOptimized: Bool { draft.selectedVersion == .polished }
    /// One auto-optimization per draft, so later recordings never re-run polish
    /// behind the user's back.
    private(set) var hasAutoOptimized = false
    var isOptimizing = false

    /// Voice partials must update the source transcript, not whichever AI version
    /// happened to be on screen when recording started.
    func prepareForVoiceRecording() {
        draft.select(.original)
    }

    func setVoiceRecording(_ active: Bool) {
        isVoiceRecording = active
    }

    /// 录音结束后的自动优化:说得乱没关系,AI 把表达理顺(忠实+清晰),原话始终可切回。
    func autoOptimizeAfterRecording() async {
        guard !hasAutoOptimized, polishService != nil,
              draft.originalText.trimmingCharacters(in: .whitespacesAndNewlines).count
                >= Self.autoOptimizeMinimumCharacters else { return }
        hasAutoOptimized = true
        await applyOptimization()
    }

    /// 表达优化(唯一档位):忠于原意,把表达变清楚。保留原始转写为 source of truth。
    func applyOptimization() async {
        let current = draft.originalText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !current.isEmpty, let polishService else { return }
        isOptimizing = true
        defer { isOptimizing = false }
        do {
            let optimized = try await polishService.polish(current)
            guard !optimized.isEmpty else { return }
            draft.applyPolishedText(optimized)
        } catch {
            errorMessage = "优化暂不可用，已保留你的原话。"
        }
    }

    func showRaw() {
        draft.select(.original)
    }

    func showOptimized() {
        draft.select(.polished)
    }

    private static let autoOptimizeMinimumCharacters = 20

    var canSubmit: Bool {
        state == .editing && !isVoiceRecording && draft.canSubmit
    }

    private struct PendingAudioPromotion {
        let fileName: String
        let promotion: AudioFileStore.StagedPromotion
    }

    private func prepareAudioForSubmission() async -> PendingAudioPromotion? {
        guard inputKind == .voiceTranscript else {
            discardAudioDrafts()
            return nil
        }
        guard !audioDraftURLs.isEmpty else { return nil }

        var mergedDraft: URL?
        do {
            let merged = try await audioStore.mergeDraftSegments(audioDraftURLs)
            mergedDraft = merged
            for oldDraft in audioDraftURLs where oldDraft != merged {
                audioStore.discardDraft(at: oldDraft)
            }
            audioDraftURLs = [merged]

            let fileName = "\(draftID.description).m4a"
            let promotion = try audioStore.stagePromotion(
                draftURL: merged,
                finalFileName: fileName
            )
            return .init(fileName: fileName, promotion: promotion)
        } catch {
            audioStore.discardDraft(at: mergedDraft)
            discardAudioDrafts()
            audioNotice = "表达可以继续保存，但这段录音未能保留。"
            return nil
        }
    }

    private func discardAudioDrafts() {
        for url in audioDraftURLs {
            audioStore.discardDraft(at: url)
        }
        audioDraftURLs = []
        audioFileName = nil
    }

    func submit() async -> Reflection? {
        guard canSubmit else { return nil }
        state = .saving
        let audioPlan = await prepareAudioForSubmission()
        do {
            let reflection: Reflection
            if inputKind == .voiceTranscript {
                reflection = try await voiceSubmission.submit(.init(
                    id: draftID, bookID: book.id, sessionID: summary.session.id, locator: locator,
                    additionalLocators: additionalLocators,
                    editedTranscript: draft.originalText,
                    audioFileName: audioPlan?.fileName,
                    polishedText: draft.polishedText,
                    linkedHighlightIDs: linkedHighlightIDs
                ))
            } else {
                reflection = try await submission.submit(.init(
                    id: draftID, bookID: book.id, sessionID: summary.session.id, locator: locator,
                    additionalLocators: additionalLocators,
                    originalText: draft.originalText,
                    polishedText: draft.polishedText,
                    linkedHighlightIDs: linkedHighlightIDs
                ))
            }
            if let audioPlan {
                do {
                    try audioStore.commitPromotion(audioPlan.promotion)
                    audioFileName = audioPlan.fileName
                    audioDraftURLs = []
                } catch {
                    audioFileName = audioPlan.fileName
                    audioDraftURLs = []
                    audioNotice = "录音已暂存，将在下次启动时完成保存。"
                }
            } else if inputKind == .voiceTranscript {
                audioFileName = nil
            }
            self.reflection = reflection
            conversation = ReflectionConversationModel(
                reflection: reflection,
                repository: reflectionRepository,
                readerAgent: readerAgent,
                makePolishService: makePolishService,
                achievements: achievements,
                recordAgentDiscussion: recordAgentDiscussion
            )
            state = .saved
            ReflectionDraftStore().clear(bookID: book.id)
            NotificationCenter.default.post(name: .reflectionArchiveDidChange, object: nil)
            // Reflection 完成 (PRD §10.4): the output is durable, celebrate quietly.
            Haptics.reflectionSaved()
            // The submission opens the Agent conversation: one user-initiated
            // discussion (FIX-01). Local-first — the save above is already durable.
            await recordAgentDiscussion?(summary.session.id)
            if let achievements {
                await achievements.handle(.reflection(reflection, connectedSource: nil, now: Date()))
            }
            return reflection
        } catch is CancellationError {
            state = .editing
            return nil
        } catch {
            state = .editing
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func markVoiceTranscript() {
        guard state == .editing else { return }
        // No voice content left (e.g. an empty transcription) is not a voice reflection.
        inputKind = draft.selectedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? .text : .voiceTranscript
    }

    func appendHighlightLink(id: UUID, text: String?) {
        if !linkedHighlightIDs.contains(id) {
            linkedHighlightIDs.append(id)
        }
        if let text = text?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty,
           !highlightTexts.contains(text) {
            highlightTexts.append(text)
        }
    }

    func applyRestoredDraft(_ pending: PendingReflectionDraft, draftAudioURLs urls: [URL]) {
        guard state == .editing else { return }
        draft = ReflectionTextDraft(
            originalText: pending.originalText,
            polishedText: pending.polishedText,
            selectedVersion: pending.selectedPolished ? .polished : .original
        )
        locator = pending.primaryLocator
        additionalLocators = pending.visitedLocators
        linkedHighlightIDs = pending.linkedHighlightIDs
        highlightTexts = pending.highlightTexts
        inputKind = pending.inputKind
        audioDraftURLs = urls
    }

    func makePendingDraft(primaryLocator: BookLocator, visitedLocators: [BookLocator]) -> PendingReflectionDraft {
        PendingReflectionDraft(
            bookID: book.id,
            sessionID: summary.session.id,
            originalText: draft.originalText,
            polishedText: draft.polishedText,
            selectedPolished: draft.selectedVersion == .polished,
            primaryLocator: primaryLocator,
            visitedLocators: visitedLocators,
            linkedHighlightIDs: linkedHighlightIDs,
            highlightTexts: highlightTexts,
            inputKind: inputKind,
            audioDraftFileNames: audioDraftURLs.map(\.lastPathComponent),
            updatedAt: Date()
        )
    }

    func discardDraftAudioFiles() {
        discardAudioDrafts()
    }

    /// Re-runs optimization when the user stops speaking in the ambient voice
    /// flow (unlike `autoOptimizeAfterRecording()`, continuing to speak lets a
    /// subsequent take polish cleanly without stale AI text blocking it).
    func optimizeAfterVoiceTake() async {
        guard polishService != nil,
              draft.originalText.trimmingCharacters(in: .whitespacesAndNewlines).count
                >= Self.autoOptimizeMinimumCharacters else { return }
        await applyOptimization()
    }

    func attachExistingReflection(_ existing: Reflection) {
        reflection = existing
        conversation = ReflectionConversationModel(
            reflection: existing,
            repository: reflectionRepository,
            readerAgent: readerAgent,
            makePolishService: makePolishService,
            achievements: achievements,
            recordAgentDiscussion: recordAgentDiscussion
        )
        state = .saved
    }

    func requestAgentReply() async {
        await conversation?.requestAgentReply()
    }
}

/// Shared state for one long-lived Reflection conversation. Both the reading-end
/// flow and Thoughts use this module so persistence, Agent streaming, retries,
/// and stack-ordered deletion have one interface and one implementation.
@MainActor @Observable
final class ReflectionConversationModel: Identifiable {
    nonisolated let id: ReflectionID
    let reflection: Reflection
    private let repository: any ReflectionRepository
    private let readerAgent: ReaderAgent
    private let achievements: AchievementModel?
    private let makePolishService: (@MainActor () async -> TranscriptPolishService?)?
    private let audioStore = AudioFileStore.live()
    private var polishService: TranscriptPolishService?
    /// Persisted each time the user sends a follow-up (FIX-01).
    let recordAgentDiscussion: AgentDiscussionRecorder?

    private(set) var messages: [ReflectionMessage] = []
    private(set) var responseProvenance: [UUID: AgentResponseProvenance] = [:]
    private(set) var streamingResponse = ""
    private(set) var connectedReflection: Reflection?
    private(set) var isResponding = false
    private(set) var isPolishing = false
    private(set) var contextDisclosure: ContextDisclosure?
    private(set) var isDeleted = false
    /// Messages load asynchronously on appear. Predicates that inspect
    /// `messages` must wait for this, so an existing reply never briefly reads
    /// as missing.
    private(set) var hasLoadedMessages = false
    private(set) var pendingUserMessage: PendingReflectionMessage?
    private(set) var audioFileName: String?
    var audioDraftURLs: [URL] = []
    private(set) var audioNotice: String?
    var draft = ReflectionTextDraft()
    var followUpText: String {
        get { draft.selectedText }
        set { draft.updateSelectedText(newValue) }
    }
    var agentNotice: String?
    var errorMessage: String?
    private var followUpID = UUID()
    private var streamingBuffer = StreamingResponseBuffer()
    private var streamingFlushTask: Task<Void, Never>?
    private var streamingFlushGeneration = 0

    private static let streamingDebounceNanoseconds: UInt64 = 50_000_000

    init(
        reflection: Reflection,
        repository: any ReflectionRepository,
        readerAgent: ReaderAgent,
        makePolishService: (@MainActor () async -> TranscriptPolishService?)? = nil,
        achievements: AchievementModel? = nil,
        recordAgentDiscussion: AgentDiscussionRecorder? = nil
    ) {
        id = reflection.id
        self.reflection = reflection
        self.audioFileName = reflection.audioFileName
        self.repository = repository
        self.readerAgent = readerAgent
        self.makePolishService = makePolishService
        self.achievements = achievements
        self.recordAgentDiscussion = recordAgentDiscussion
    }

    var latestUserMessageID: UUID? {
        messages.last(where: { $0.author == .user })?.id
    }

    var canDeleteRoot: Bool { latestUserMessageID == nil }

    var canPolish: Bool {
        polishService != nil && !draft.originalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The Reflection is saved but no Agent reply has been persisted yet. This
    /// covers both a failed attempt in this session and reopening a Reflection
    /// that never got one (saved offline, or before a Provider was configured)
    /// — the automatic path only retries when Thoughts next loads.
    var isAwaitingFirstReply: Bool {
        hasLoadedMessages && !isDeleted && !isResponding
            && !messages.contains { $0.author == .agent }
    }

    func load() async {
        if let makePolishService {
            polishService = await makePolishService()
        }
        do {
            try await reloadMessages()
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func polishDraft() async {
        let original = draft.originalText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.isEmpty, let polishService, !isPolishing else { return }
        isPolishing = true
        defer { isPolishing = false }
        do {
            let polished = try await polishService.polish(original)
            guard !polished.isEmpty else { return }
            draft.applyPolishedText(polished)
        } catch {
            errorMessage = "整理暂不可用，已保留你的原话。"
        }
    }

    func requestAgentReply() async {
        guard !isResponding, !isDeleted else { return }
        await consume(readerAgent.respond(to: reflection.id))
    }

    func send() async {
        let text = draft.selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isResponding, !isDeleted, pendingUserMessage == nil, !text.isEmpty else { return }
        let id = followUpID
        followUpID = UUID()
        let fileName = audioDraftURLs.isEmpty ? nil : "\(id.uuidString.lowercased()).m4a"
        let pending = PendingReflectionMessage(
            id: id,
            content: text,
            audioFileName: fileName,
            audioDraftURLs: audioDraftURLs,
            deliveryState: .sending
        )
        pendingUserMessage = pending
        draft.clear()
        await deliverPendingMessage(pending)
    }

    func retryPendingSend() async {
        guard !isResponding, !isDeleted,
              let pendingUserMessage,
              pendingUserMessage.deliveryState == .failed else { return }
        self.pendingUserMessage?.deliveryState = .sending
        await deliverPendingMessage(pendingUserMessage)
    }

    private struct PendingMessageAudio {
        let fileName: String
        let promotion: AudioFileStore.StagedPromotion
    }

    private func prepareAudioForMessage(_ pending: PendingReflectionMessage) async -> PendingMessageAudio? {
        guard let fileName = pending.audioFileName, !pending.audioDraftURLs.isEmpty else { return nil }
        var mergedDraft: URL?
        do {
            let merged = try await audioStore.mergeDraftSegments(pending.audioDraftURLs)
            mergedDraft = merged
            for oldDraft in pending.audioDraftURLs where oldDraft != merged {
                audioStore.discardDraft(at: oldDraft)
            }
            let promotion = try audioStore.stagePromotion(draftURL: merged, finalFileName: fileName)
            return .init(fileName: fileName, promotion: promotion)
        } catch {
            audioStore.discardDraft(at: mergedDraft)
            audioNotice = "这条追问可以继续发送，但录音未能保留。"
            return nil
        }
    }

    private func deliverPendingMessage(_ pending: PendingReflectionMessage) async {
        let audio = await prepareAudioForMessage(pending)
        await consume(readerAgent.continueDiscussion(
            on: reflection.id,
            messageID: pending.id,
            text: pending.content,
            audioFileName: audio?.fileName
        ))
        if messages.contains(where: { $0.id == pending.id }) {
            if let audio {
                do {
                    try audioStore.commitPromotion(audio.promotion)
                } catch {
                    audioNotice = "录音已暂存，将在下次启动时完成保存。"
                }
            }
            audioDraftURLs = []
            pendingUserMessage = nil
            // The follow-up persisted: one user-initiated discussion (FIX-01), and
            // the user's own words are now in the thread (Questioner signal).
            if let sessionID = reflection.sessionID {
                await recordAgentDiscussion?(sessionID)
            }
            if let achievements {
                await achievements.handle(.reflection(reflection, connectedSource: nil, now: Date()))
            }
        } else if pendingUserMessage?.id == pending.id {
            if let audio {
                audioStore.rollbackPromotion(audio.promotion)
                audioDraftURLs = [audio.promotion.draftURL]
                pendingUserMessage?.audioDraftURLs = [audio.promotion.draftURL]
            }
            pendingUserMessage?.deliveryState = .failed
        }
    }

    func deleteMessageAudio(_ messageID: UUID) async {
        guard let message = messages.first(where: { $0.id == messageID }),
              let fileName = message.audioFileName else { return }
        do {
            try await repository.updateAudioFileName(nil, forMessageID: messageID)
            await removeWaveformCache(fileName: fileName)
            audioStore.discardSaved(fileName: fileName)
            try await reloadMessages()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Returns true only when the root Reflection was deleted and the whole
    /// conversation should disappear from its presenting UI.
    func deleteAudio() async {
        guard let audioFileName else { return }
        do {
            try await repository.updateAudioFileName(nil, for: reflection.id)
            await removeWaveformCache(fileName: audioFileName)
            audioStore.discardSaved(fileName: audioFileName)
            self.audioFileName = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func removeWaveformCache(fileName: String) async {
        guard let metadata = try? await audioStore.metadata(for: fileName) else { return }
        try? await AudioWaveformStore.shared.remove(cacheKey: metadata.checksum)
    }

    func deleteLatestUserTurn() async -> Bool {
        guard !isResponding, !isDeleted else { return false }
        let deletingAudioFileName = messages.last(where: { $0.author == .user })?.audioFileName
        do {
            switch try await repository.deleteLatestUserTurn(in: reflection.id) {
            case .deletedFollowUp:
                if let deletingAudioFileName {
                    await removeWaveformCache(fileName: deletingAudioFileName)
                }
                audioStore.discardSaved(fileName: deletingAudioFileName)
                try await reloadMessages()
                NotificationCenter.default.post(name: .reflectionArchiveDidChange, object: nil)
                agentNotice = nil
                contextDisclosure = nil
                return false
            case .deletedConversation:
                if let audioFileName {
                    await removeWaveformCache(fileName: audioFileName)
                }
                audioStore.discardSaved(fileName: audioFileName)
                audioFileName = nil
                messages = []
                responseProvenance = [:]
                isDeleted = true
                NotificationCenter.default.post(name: .reflectionArchiveDidChange, object: nil)
                return true
            }
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func consume(_ stream: AsyncStream<ReaderAgentEvent>) async {
        isResponding = true
        cancelStreamingFlush()
        streamingBuffer.begin()
        streamingResponse = ""
        agentNotice = nil
        contextDisclosure = nil
        // Runs on return, i.e. after `reloadMessages()` at the end of this
        // method — `isAwaitingFirstReply` depends on that order, otherwise a
        // completed reply would briefly read as missing.
        defer { isResponding = false }
        var didComplete = false
        for await event in stream {
            switch event {
            case .started:
                break
            case .contextPrepared(let connection):
                if let connection {
                    connectedReflection = try? await repository.reflection(id: connection.sourceReflectionID)
                    if let connectedReflection, let achievements {
                        await achievements.handle(.reflection(
                            reflection,
                            connectedSource: .init(reflection: connectedReflection, bookID: connectedReflection.bookID),
                            now: Date()
                        ))
                    }
                }
            case .textDelta(let text):
                streamingBuffer.append(text)
                scheduleStreamingFlush()
            case .citationsValidated(let provenance):
                if let messageID = provenance.evidence.first?.messageID {
                    responseProvenance[messageID] = provenance
                }
            case .completed:
                flushStreamingResponse()
                cancelStreamingFlush()
                streamingBuffer.complete()
                streamingResponse = ""
                didComplete = true
            case .summaryGenerated:
                break
            case .contextDisclosed(let disclosure):
                contextDisclosure = disclosure
            case .cancelled:
                agentNotice = nil
            case .failed(.providerNotConfigured):
                agentNotice = "你的表达已经保存在本机。配置好 AI 服务后，回到想法页就会继续回应。"
            case .failed(let failure):
                agentNotice = Self.message(for: failure)
            }
        }
        if !didComplete {
            flushStreamingResponse()
            cancelStreamingFlush()
            streamingBuffer.discardPending()
        }
        do {
            try await reloadMessages()
            NotificationCenter.default.post(name: .reflectionArchiveDidChange, object: nil)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func reloadMessages() async throws {
        messages = try await repository.messages(for: reflection.id)
        if let pendingUserMessage,
           messages.contains(where: { $0.id == pendingUserMessage.id }) {
            self.pendingUserMessage = nil
        }
        var loaded: [UUID: AgentResponseProvenance] = [:]
        for message in messages where message.author == .agent {
            loaded[message.id] = try await repository.provenance(for: message.id)
        }
        responseProvenance = loaded
        hasLoadedMessages = true
    }

    private static func withoutCitationBlock(_ content: String) -> String {
        guard let range = content.range(of: "---CITATIONS---") else { return content }
        return String(content[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func scheduleStreamingFlush() {
        guard streamingFlushTask == nil else { return }
        let generation = streamingFlushGeneration
        streamingFlushTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: Self.streamingDebounceNanoseconds)
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            self.flushStreamingResponse(generation: generation)
        }
    }

    private func cancelStreamingFlush() {
        streamingFlushGeneration &+= 1
        streamingFlushTask?.cancel()
        streamingFlushTask = nil
    }

    private func flushStreamingResponse(generation: Int? = nil) {
        guard generation == nil || generation == streamingFlushGeneration else { return }
        guard streamingBuffer.hasPendingText else {
            streamingFlushTask = nil
            return
        }
        streamingFlushTask = nil
        let next = Perf.shared.timed(.streamDelta) {
            streamingBuffer.flush(using: Self.withoutCitationBlock)
        }
        if streamingResponse != next {
            streamingResponse = next
        }
    }

    private static func message(for failure: ReaderAgentFailure) -> String {
        switch failure {
        case .missingReflection, .persistence: "表达已保存，但回应暂时无法继续。"
        case .providerNotConfigured: "表达已经保存在本机。"
        case .emptyResponse: "这次没有收到可显示的回应，可以稍后重试。"
        case .emptyUserMessage: "先写下一点想继续说的内容。"
        case .runtime(.authentication): "当前模型配置无法通过验证，表达仍已保存。"
        case .runtime(.rateLimited): "回应有点拥挤，可以稍后再试。"
        case .runtime(.network), .runtime(.providerUnavailable): "现在网络不可用，表达仍已保存在本机。"
        case .runtime(.malformedProviderResponse), .runtime(.budgetExceeded), .runtime(.unknown):
            "这次回应没有完成，表达仍已保存在本机。"
        }
    }
}

struct SessionReflectionSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var model: SessionReflectionModel
    let onSaved: @MainActor (Reflection) -> Void
    var openCitation: ((AgentResponseEvidence) -> Void)?
    @State private var confirmsDiscard = false
    @State private var activeHighlightIndex = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if model.reflection == nil {
                    ScrollView {
                        VStack(alignment: .leading, spacing: ElsepageSpacing.lg) {
                            header
                            editor
                        }
                        .padding(ElsepageSpacing.page)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .studyPaperCanvas()
                    Rectangle()
                        .fill(ElsepageColor.border)
                        .frame(height: ElsepageBorder.hairline)
                    VoiceReflectionControls(
                        editableText: Binding(
                            get: { model.text },
                            set: { model.text = $0 }
                        ),
                        audioDraftURLs: Binding(
                            get: { model.audioDraftURLs },
                            set: { model.audioDraftURLs = $0 }
                        ),
                        contextualStrings: speechContextualStrings(
                            for: model.book,
                            highlightTexts: model.highlightTexts
                        ),
                        canPolish: model.canPolish,
                        onPolish: { await model.applyOptimization() },
                        onAutoPolish: { await model.autoOptimizeAfterRecording() },
                        onRecordingStart: { model.prepareForVoiceRecording() },
                        onVoiceTranscript: { model.markVoiceTranscript() },
                        onRecordingStateChange: { model.setVoiceRecording($0) }
                    )
                    .padding(.horizontal, ElsepageSpacing.page)
                    .padding(.vertical, ElsepageSpacing.md)
                    .background(ElsepageColor.surface)
                    .transition(.moment(reduceMotion))
                } else if let conversation = model.conversation {
                    ReflectionConversationView(
                        model: conversation,
                        header: AnyView(savedSessionBanner),
                        openCitation: openCitation,
                        contextualStrings: speechContextualStrings(for: model.book),
                        onConversationDeleted: { dismiss() }
                    )
                    .transition(.moment(reduceMotion))
                }
            }
            // Reflection 完成 (PRD §10.3): the editor hands over to the saved
            // conversation with a quiet cross-fade.
            .animation(ElsepageMotion.moment(reduceMotion), value: model.reflection?.id)
            .navigationTitle("留下些什么")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(model.reflection == nil ? "这次不写" : "完成") {
                        if model.reflection == nil,
                           !model.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            confirmsDiscard = true
                        } else {
                            dismiss()
                        }
                    }
                    // Skipping is the way out, not the thing to do: it stays
                    // quiet so "保存" is the one the page points at. Plain
                    // drops the glass capsule iOS 26 gives every toolbar item,
                    // which made the two look equally important.
                    .buttonStyle(.plain)
                    .fixedSize()
                    .foregroundStyle(Color.elsepageTextSecondary)
                    .accessibilityHint(
                        model.reflection == nil ? "只跳过这一次，下次读完还会再问你" : ""
                    )
                }
                if model.reflection == nil { ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        Task {
                            if let reflection = await model.submit() {
                                onSaved(reflection)
                                await model.requestAgentReply()
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(ElsepageColor.accent)
                    .foregroundStyle(ElsepageColor.onAccent)
                    .disabled(!model.canSubmit)
                } }
            }
            .task { await model.refreshPolish() }
            .achievementToast(model.achievements)
        }
        .presentationBackground { Color.clear.studyPaperCanvas() }
        // Closing the editor must be a deliberate act. Swiping it away used to
        // count as "今天先不了"; the toolbar now says "这次不写", and a non-empty
        // draft asks before it is lost. A skip closes the card for this run
        // only — the session is not written off permanently.
        .interactiveDismissDisabled(model.reflection == nil)
        // An alert, not a confirmation dialog: on iOS 26 the sheet form drops
        // the cancel action when the keyboard is up, leaving the destructive
        // button as the only way out.
        .alert("放弃这次想法？", isPresented: $confirmsDiscard) {
            Button("继续写", role: .cancel) {}
            Button("放弃并关闭", role: .destructive) { dismiss() }
        } message: {
            Text("已经写下的内容不会保存。跳过只影响这一次，下次读完还会再问你。")
        }
        .alert("暂时无法保存", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("好") {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Swiss draft card header: identity + raw/polished toggle
            HStack(spacing: ElsepageSpacing.sm) {
                Text(model.showingOptimized ? "AI 优化版" : "落笔")
                    .font(ElsepageFont.studyMeta)
                    .tracking(0.2)
                    .foregroundStyle(model.showingOptimized ? ElsepageColor.accent : ElsepageColor.textSecondary)
                Spacer(minLength: 0)
                if model.isOptimizing {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("正在优化表达…")
                            .font(.caption)
                            .foregroundStyle(ElsepageColor.textSecondary)
                    }
                } else if model.optimizedText != nil {
                    Button(model.showingOptimized ? "查看我的原话" : "查看 AI 优化版") {
                        if model.showingOptimized { model.showRaw() } else { model.showOptimized() }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ElsepageColor.accent)
                    .buttonStyle(.plain)
                    .frame(minHeight: 32)
                    .accessibilityLabel("切换原话与优化版")
                } else {
                    Text("仅保存在本机")
                        .font(.caption)
                        .foregroundStyle(ElsepageColor.textTertiary)
                }
            }
            .padding(.horizontal, 2)
            .padding(.bottom, 8)

            ReflectionTextEditor(
                text: $model.text,
                placeholder: "合上书的这一刻，脑海里留下了什么？",
                minimumHeight: 152
            )
            .padding(.horizontal, 2)
            .padding(.bottom, 6)
            .accessibilityLabel("本次阅读感想")

            Rectangle()
                .fill(ElsepageColor.border)
                .frame(height: ElsepageBorder.hairline)

            HStack(spacing: ElsepageSpacing.sm) {
                Text(draftFooterHint)
                    .font(ElsepageFont.studyMeta)
                    .foregroundStyle(ElsepageColor.textTertiary)
                    .lineLimit(1)
                Spacer(minLength: 8)
                let count = model.text.trimmingCharacters(in: .whitespacesAndNewlines).count
                if count > 0 {
                    Text("\(count) 字")
                        .font(ElsepageFont.studyMeta)
                        .foregroundStyle(ElsepageColor.textSecondary)
                }
            }
            .padding(.vertical, 10)
        }
    }

    private var draftFooterHint: String {
        if model.isVoiceRecording { return "结束录音后即可保存" }
        if !model.canSubmit { return "写下或说出一两句即可保存" }
        return "先保存在本机，随后邀请页外回应"
    }

    /// Unique non-empty highlight quotes from this reading session, ordered with
    /// the focused locator quote first so the user always sees what sparked them.
    private var anchorQuotes: [String] {
        var result: [String] = []
        var seen: Set<String> = []
        let candidates = [model.locator.textHighlight].compactMap { $0 } + model.highlightTexts
        for raw in candidates {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                ElsepageBookCover(
                    image: nil,
                    title: model.book.title,
                    author: model.book.author,
                    seed: ElsepageBookCoverMetrics.seed(for: model.book.id.rawValue),
                    showsShadow: true,
                    width: 28,
                    cornerRadius: 3
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.book.title)
                        .font(ElsepageFont.studyBookTitle)
                        .tracking(0.2)
                        .foregroundStyle(ElsepageColor.textPrimary)
                        .lineLimit(1)
                    if !sessionTelemetryParts.isEmpty {
                        Text(sessionTelemetryParts.joined(separator: " · "))
                            .font(ElsepageFont.studyMeta)
                            .foregroundStyle(ElsepageColor.textTertiary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
            }

            Rectangle()
                .fill(ElsepageColor.border)
                .frame(height: ElsepageBorder.hairline)

            if !anchorQuotes.isEmpty {
                highlightAnchorCard(quotes: anchorQuotes)
            } else {
                Text(durationLine)
                    .font(ElsepageFont.studyEmptyWhisper)
                    .tracking(0.5)
                    .lineSpacing(8)
                    .foregroundStyle(ElsepageColor.textPrimary)
            }

            if let audioNotice = model.audioNotice {
                Label(audioNotice, systemImage: "waveform.badge.exclamationmark")
                    .font(.footnote)
                    .foregroundStyle(ElsepageColor.textSecondary)
            }
        }
    }

    /// Compact context strip displayed above the saved conversation modules.
    private var savedSessionBanner: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                ElsepageBookCover(
                    image: nil,
                    title: model.book.title,
                    author: model.book.author,
                    seed: ElsepageBookCoverMetrics.seed(for: model.book.id.rawValue),
                    showsShadow: true,
                    width: 26,
                    cornerRadius: 3
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.book.title)
                        .font(ElsepageFont.studyBookTitle)
                        .tracking(0.2)
                        .foregroundStyle(ElsepageColor.textPrimary)
                        .lineLimit(1)
                    if !sessionTelemetryParts.isEmpty {
                        Text(sessionTelemetryParts.joined(separator: " · "))
                            .font(ElsepageFont.studyMeta)
                            .foregroundStyle(ElsepageColor.textTertiary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
            }
            if let firstQuote = anchorQuotes.first {
                Text("「\(firstQuote)」")
                    .font(ElsepageFont.studyQuote)
                    .lineSpacing(7)
                    .foregroundStyle(ElsepageColor.textSecondary)
                    .lineLimit(2)
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(ElsepageColor.accent.opacity(0.6))
                            .frame(width: 2)
                    }
            }
            Rectangle()
                .fill(ElsepageColor.border)
                .frame(height: ElsepageBorder.hairline)
        }
        .padding(.bottom, 2)
    }

    private func highlightAnchorCard(quotes: [String]) -> some View {
        let safeIndex = min(activeHighlightIndex, max(0, quotes.count - 1))
        let quote = quotes[safeIndex]

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("刚刚划下的句子")
                    .font(ElsepageFont.studyMeta)
                    .tracking(0.2)
                    .foregroundStyle(ElsepageColor.textTertiary)
                Spacer(minLength: 0)
                if quotes.count > 1 {
                    Button {
                        withAnimation(ElsepageMotion.interactive(reduceMotion: reduceMotion)) {
                            activeHighlightIndex = (safeIndex + 1) % quotes.count
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text("\(safeIndex + 1) / \(quotes.count)")
                                .font(ElsepageFont.studyMeta)
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(ElsepageColor.accent)
                        .frame(minHeight: 32)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("切换下一条本次划线")
                }
            }

            Text("「\(quote)」")
                .font(ElsepageFont.studyQuote)
                .lineSpacing(7)
                .foregroundStyle(ElsepageColor.textPrimary)
                .lineLimit(4)
        }
        .padding(.vertical, 12)
        .padding(.leading, 14)
        .padding(.trailing, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ElsepageColor.surface,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(
                topLeadingRadius: 10,
                bottomLeadingRadius: 10,
                bottomTrailingRadius: 0,
                topTrailingRadius: 0,
                style: .continuous
            )
            .fill(ElsepageColor.accent)
            .frame(width: 2)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(ElsepageColor.border, lineWidth: ElsepageBorder.hairline)
        }
    }

    private var sessionTelemetryParts: [String] {
        var parts: [String] = []
        if model.summary.session.endedAt != nil {
            let minutes = Int((model.summary.readingDuration / 60).rounded(.down))
            if minutes > 0 { parts.append("\(minutes) 分钟") }
        }
        if let progress = model.summary.progressDelta, progress > 0 {
            let percent = Int((progress * 100).rounded())
            if percent > 0 { parts.append("+\(percent)%") }
        }
        let highlights = model.summary.session.highlightCount
        let notes = model.summary.session.noteCount
        if highlights > 0 { parts.append("\(highlights) 处划线") }
        if notes > 0 { parts.append("\(notes) 条批注") }
        return parts
    }

    private var durationLine: String {
        guard model.summary.session.endedAt != nil else { return "这句话让你想到什么？" }
        let minutes = Int((model.summary.readingDuration / 60).rounded(.down))
        return minutes > 0 ? "这一段约 \(minutes) 分钟，留下了什么念头？" : "读完这一段，留下了什么念头？"
    }

    private func disclosureLine(_ disclosure: ContextDisclosure) -> String {
        var parts: [String] = []
        if disclosure.retrievedBookEvidenceCount > 0 {
            parts.append("参考了已读部分 \(disclosure.retrievedBookEvidenceCount) 处书内内容")
        } else if disclosure.includedNearbyPassage {
            parts.append("参考了你正在读的这段原文")
        } else {
            parts.append("回应仅基于你的想法与对话")
        }
        if disclosure.connectedReflectionID != nil {
            parts.append("连接过去的一则想法")
        }
        parts.append("准备用时 \(Self.durationText(disclosure.routingDuration + disclosure.retrievalDuration))")
        return parts.joined(separator: "，")
    }

    private static func durationText(_ duration: Duration) -> String {
        let components = duration.components
        let seconds = Double(components.seconds) + Double(components.attoseconds) / 1_000_000_000_000_000_000
        return String(format: "%.1f 秒", seconds)
    }
}

/// Phrases worth biasing speech recognition toward.
///
/// The recognizer decodes one locale at a time, so a book's Latin-script title or
/// author is exactly the kind of word it renders as a Chinese homophone. Title
/// and author are also the only reading context both recording surfaces already
/// hold, so this needs no extra lookup. Terms drawn from the passage being read
/// would bias better, but that needs a lookup and term extraction — worth doing
/// only once measurement shows biasing moves the needle at all.
func speechContextualStrings(for book: Book, highlightTexts: [String] = []) -> [String] {
    // Ordering and the cap live in `SpeechBiasTerms` so they can be tested; this
    // only supplies the book's own fields.
    SpeechBiasTerms.terms(
        alwaysInclude: [book.title, book.author ?? ""],
        highlightedTexts: highlightTexts
    )
}

struct ReflectionConversationView: View {
    @Bindable var model: ReflectionConversationModel
    var header: AnyView? = nil
    /// Optional content rendered after the conversation's messages but before
    /// the composer. The Thoughts record world uses this for “这次留下” and
    /// evidence without duplicating the conversation state machine.
    var recordExtras: AnyView? = nil
    var rootTextOverride: String? = nil
    var showsInlineProvenance: Bool = true
    var openCitation: ((AgentResponseEvidence) -> Void)?
    /// Biasing phrases for the follow-up composer's recording. The caller holding
    /// the Book supplies them; without it the composer records unbiased.
    var contextualStrings: [String] = []
    var onConversationDeleted: @MainActor () -> Void = {}
    @State private var confirmsDeletion = false
    @State private var isVoiceInputActive = false
    @State private var isComposerFocused = false
    @AppStorage("profile.userDisplayName") private var userDisplayName = "我"
    @AppStorage("profile.assistantDisplayName") private var assistantDisplayName = "页外"
    private func normalizedIdentity(_ value: String, fallback: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: ElsepageSpacing.md) {
                    if let header { header }
                    if let audioNotice = model.audioNotice {
                        Label(audioNotice, systemImage: "waveform.badge.exclamationmark")
                            .font(.footnote)
                            .foregroundStyle(ElsepageColor.textSecondary)
                    }

                    // Primary user reflection module (highest visual authority):
                    // written straight onto the cotton paper in WenKai.
                    VStack(alignment: .leading, spacing: 8) {
                        if !model.messages.isEmpty || model.isResponding || model.pendingUserMessage != nil {
                            HStack(alignment: .firstTextBaseline) {
                                Text(normalizedIdentity(userDisplayName, fallback: "我"))
                                    .font(ElsepageFont.studyMeta)
                                    .tracking(0.4)
                                    .foregroundStyle(ElsepageColor.textSecondary)
                                Spacer(minLength: 8)
                                Text(ElsepageDateFormat.dateTime(model.reflection.createdAt))
                                    .font(ElsepageFont.studyMeta)
                                    .foregroundStyle(ElsepageColor.textTertiary)
                            }
                        }
                        userTurn(
                            text: rootTextOverride ?? model.reflection.displayText,
                            canDelete: model.canDeleteRoot
                        )
                        if let audioFileName = model.audioFileName {
                            ReflectionAudioAttachment(
                                fileName: audioFileName,
                                onDelete: { Task { await model.deleteAudio() } }
                            )
                            .padding(.top, 2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    ForEach(model.messages) { message in
                        if message.author == .agent {
                            swissAgentModule(for: message)
                        } else {
                            swissFollowUpUserModule(for: message)
                        }
                    }

                    if let pending = model.pendingUserMessage {
                        VStack(alignment: .leading, spacing: 8) {
                            SelectableTextBody(
                                content: pending.content,
                                textStyle: .body,
                                fontName: ReflectionEditorTypography.fontName,
                                fontSize: ReflectionEditorTypography.baseSize,
                                lineSpacing: ReflectionEditorTypography.lineSpacing
                            )
                            switch pending.deliveryState {
                            case .sending:
                                Label("发送中…", systemImage: "clock")
                                    .font(ElsepageFont.studyMeta)
                                    .foregroundStyle(ElsepageColor.textSecondary)
                            case .failed:
                                Button("重新发送") {
                                    Task { await model.retryPendingSend() }
                                }
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(ElsepageColor.accent)
                                .frame(minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .id(pending.id)
                    }

                    if !model.streamingResponse.isEmpty || model.isResponding {
                        if model.streamingResponse.isEmpty {
                            HStack(spacing: 8) {
                                StudyBreathingDot()
                                Text("页外正在翻阅你的笔记…")
                                    .font(ElsepageFont.studyEmptyWhisper)
                                    .tracking(0.5)
                                    .foregroundStyle(ElsepageColor.textSecondary)
                            }
                            .padding(.vertical, 6)
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(normalizedIdentity(assistantDisplayName, fallback: "页外"))
                                    .font(ElsepageFont.studyMeta)
                                    .tracking(0.4)
                                    .foregroundStyle(ElsepageColor.accent)
                                AgentMarkdownText(
                                    content: model.streamingResponse,
                                    textStyle: .callout,
                                    isSecondary: true,
                                    lineSpacing: 7
                                )
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                ElsepageColor.surfaceSecondary,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .overlay(alignment: .leading) {
                                Rectangle()
                                    .fill(ElsepageColor.accent)
                                    .frame(width: 2)
                                    .padding(.vertical, 12)
                            }
                        }
                    }
                    Color.clear.frame(height: 1).id("reflection-agent-response")

                    if let connected = model.connectedReflection {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "link")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(ElsepageColor.accent)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 6) {
                                Text("关联过去的你")
                                    .font(ElsepageFont.studyMeta)
                                    .tracking(0.4)
                                    .foregroundStyle(ElsepageColor.accent)
                                Text(connected.originalText)
                                    .font(ElsepageFont.studyQuote)
                                    .lineSpacing(7)
                                    .foregroundStyle(ElsepageColor.textPrimary)
                                    .lineLimit(3)
                            }
                        }
                        .padding(13)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            ElsepageColor.surface,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(ElsepageColor.border, lineWidth: ElsepageBorder.hairline)
                        }
                    }

                    if let notice = model.agentNotice {
                        Text(notice)
                            .font(.footnote)
                            .foregroundStyle(ElsepageColor.textSecondary)
                    }
                    if model.isAwaitingFirstReply {
                        Button("让页外回应") {
                            Task { await model.requestAgentReply() }
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(ElsepageColor.accent)
                        .frame(minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    if let disclosure = model.contextDisclosure {
                        Label(disclosureLine(disclosure), systemImage: "doc.text.magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(ElsepageColor.textTertiary)
                            .textSelection(.enabled)
                    }

                    if let recordExtras {
                        recordExtras
                            .padding(.top, 4)
                    }

                    ReflectionComposer(
                        model: model,
                        isVoiceInputActive: $isVoiceInputActive,
                        isFocused: $isComposerFocused,
                        contextualStrings: contextualStrings
                    )
                    .padding(12)
                    .elsepageCardSurface(
                        radius: ElsepageRadius.card,
                        fill: ElsepageColor.surface,
                        border: true
                    )

                    Color.clear.frame(height: 1).id("reflection-conversation-bottom")
                }
                .padding(ElsepageSpacing.page)
                .background(ConversationTouchDelivery())
                .contentShape(Rectangle())
                .onTapGesture {
                    if isComposerFocused { isComposerFocused = false }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .defaultScrollAnchor(.bottom)
            .onChange(of: isComposerFocused) { _, focused in
                Perf.shared.event("composer.focus changed=\(focused)")
            }
            .onChange(of: model.messages.count) { _, _ in
                proxy.scrollTo("reflection-conversation-bottom", anchor: .bottom)
            }
            .onChange(of: model.pendingUserMessage?.id) { _, id in
                if let id {
                    withAnimation(.snappy(duration: 0.2)) {
                        proxy.scrollTo(id, anchor: .bottom)
                    }
                }
            }
            .onChange(of: model.streamingResponse.isEmpty) { _, isEmpty in
                if !isEmpty { proxy.scrollTo("reflection-agent-response", anchor: .bottom) }
            }
        }
        .studyPaperCanvas()
        .toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .task { await model.load() }
        .alert("删除这次记录？", isPresented: $confirmsDeletion) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                Task {
                    if await model.deleteLatestUserTurn() { onConversationDeleted() }
                }
            }
        } message: {
            Text(model.canDeleteRoot
                 ? "这会删除整个会话及其中的 AI 回应，且无法撤销。"
                 : "这会删除最新一条阅读记录，以及它之后的 AI 回应。")
        }
        .alert("暂时无法完成操作", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) { Button("好") {} } message: { Text(model.errorMessage ?? "") }
    }

    private func swissAgentModule(for message: ReflectionMessage) -> some View {
        let provenanceData = model.responseProvenance[message.id] ?? .init(evidence: [], citations: [])
        let hasProvenance = showsInlineProvenance && !provenanceData.evidence.isEmpty

        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(normalizedIdentity(assistantDisplayName, fallback: "页外"))
                        .font(ElsepageFont.studyMeta)
                        .tracking(0.4)
                        .foregroundStyle(ElsepageColor.accent)
                    Spacer(minLength: 8)
                    Text(ElsepageDateFormat.dateTime(message.createdAt))
                        .font(ElsepageFont.studyMeta)
                        .foregroundStyle(ElsepageColor.textTertiary)
                }

                AgentMarkdownText(
                    content: message.content,
                    provenance: provenanceData,
                    openCitation: openCitation,
                    textStyle: .callout,
                    citationStyle: .label,
                    lineSpacing: 7
                )
                .copyMessageContextMenu(
                    content: message.content,
                    authorLabel: assistantDisplayName,
                    date: message.createdAt
                )
            }
            .padding(14)

            if hasProvenance {
                Rectangle()
                    .fill(ElsepageColor.border)
                    .frame(height: ElsepageBorder.hairline)
                provenance(for: message)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ElsepageColor.surfaceSecondary,
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(ElsepageColor.accent)
                .frame(width: 2)
                .padding(.vertical, 12)
        }
    }

    private func swissFollowUpUserModule(for message: ReflectionMessage) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(normalizedIdentity(userDisplayName, fallback: "我"))
                    .font(ElsepageFont.studyMeta)
                    .tracking(0.4)
                    .foregroundStyle(ElsepageColor.textSecondary)
                Spacer(minLength: 8)
                Text(ElsepageDateFormat.dateTime(message.createdAt))
                    .font(ElsepageFont.studyMeta)
                    .foregroundStyle(ElsepageColor.textTertiary)
            }

            SelectableTextBody(
                content: message.content,
                textStyle: .body,
                fontName: ReflectionEditorTypography.fontName,
                fontSize: ReflectionEditorTypography.baseSize,
                lineSpacing: ReflectionEditorTypography.lineSpacing
            )
            .copyMessageContextMenu(
                content: message.content,
                authorLabel: userDisplayName,
                date: message.createdAt,
                onDelete: message.id == model.latestUserMessageID
                    ? { confirmsDeletion = true }
                    : nil
            )

            if let audioFileName = message.audioFileName {
                ReflectionAudioAttachment(
                    fileName: audioFileName,
                    onDelete: { Task { await model.deleteMessageAudio(message.id) } }
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func userTurn(text: String, canDelete: Bool) -> some View {
        SelectableTextBody(
            content: text,
            textStyle: .body,
            fontName: ReflectionEditorTypography.fontName,
            fontSize: ReflectionEditorTypography.baseSize,
            lineSpacing: ReflectionEditorTypography.lineSpacing
        )
        .copyMessageContextMenu(
            content: text,
            authorLabel: userDisplayName,
            date: model.reflection.createdAt,
            onDelete: canDelete ? { confirmsDeletion = true } : nil
        )
    }

    @ViewBuilder private func provenance(for message: ReflectionMessage) -> some View {
        if let provenance = model.responseProvenance[message.id] {
            let citedIDs = Set(provenance.citations.map(\.evidenceID))
            let cited = provenance.evidence.filter { citedIDs.contains($0.id) }
            let shown = cited.isEmpty ? provenance.evidence : cited
            if !shown.isEmpty {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(shown) { evidence in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(evidence.title ?? evidence.kind.title)
                                    .font(ElsepageFont.studyBookTitle)
                                    .tracking(0.2)
                                    .foregroundStyle(ElsepageColor.textSecondary)
                                Text(evidence.excerpt)
                                    .font(ElsepageFont.studyQuote)
                                    .lineSpacing(7)
                                    .foregroundStyle(ElsepageColor.textPrimary)
                                    .lineLimit(3)
                                if evidence.locator != nil {
                                    Button("回看原文") { openCitation?(evidence) }
                                        .font(.footnote.weight(.medium))
                                        .foregroundStyle(ElsepageColor.accent)
                                        .frame(minHeight: 44, alignment: .leading)
                                        .contentShape(Rectangle())
                                        .buttonStyle(.plain)
                                }
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(ElsepageColor.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(ElsepageColor.border, lineWidth: ElsepageBorder.hairline)
                            }
                        }
                    }
                    .padding(.top, 4)
                } label: {
                    Label(evidenceSummary(shown), systemImage: "link")
                        .font(.caption)
                        .foregroundStyle(Color.elsepageTextTertiary)
                }
                .tint(Color.elsepageTextSecondary)
            }
        }
    }

    private func evidenceSummary(_ evidence: [AgentResponseEvidence]) -> String {
        let bookCount = evidence.filter {
            $0.kind == .bookPassage || $0.kind == .nearbyPassage
        }.count
        let pastCount = evidence.filter { $0.kind == .pastReflection }.count
        var parts: [String] = []
        if bookCount > 0 { parts.append("\(bookCount) 段原文") }
        if pastCount > 0 { parts.append("\(pastCount) 条过往记录") }
        let detail = parts.isEmpty ? "\(evidence.count) 条来源" : parts.joined(separator: " · ")
        return "依据 · \(detail)"
    }

    private func disclosureLine(_ disclosure: ContextDisclosure) -> String {
        var parts: [String] = []
        if disclosure.retrievedBookEvidenceCount > 0 {
            parts.append("参考了已读部分 \(disclosure.retrievedBookEvidenceCount) 处书内内容")
        } else if disclosure.includedNearbyPassage {
            parts.append("参考了你正在读的这段原文")
        } else {
            parts.append("回应仅基于你的想法与对话")
        }
        if disclosure.connectedReflectionID != nil { parts.append("连接过去的一则想法") }
        return parts.joined(separator: "，")
    }
}

/// Slowly breathing pine dot shown while 「页外」 is thinking.
private struct StudyBreathingDot: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathing = false

    var body: some View {
        Circle()
            .fill(ElsepageColor.accent)
            .frame(width: 6, height: 6)
            .opacity(breathing ? 0.3 : 1)
            .scaleEffect(breathing ? 0.8 : 1)
            .animation(
                reduceMotion ? nil : .easeInOut(duration: 1.15).repeatForever(autoreverses: true),
                value: breathing
            )
            .onAppear { breathing = true }
            .accessibilityHidden(true)
    }
}

/// Only the conversation's outer scroll container opts out of delayed delivery.
/// UIKit still owns long-press recognition and cancellation when scrolling begins.
private struct ConversationTouchDelivery: UIViewRepresentable {
    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: Probe, context: Context) { uiView.attach() }

    static func dismantleUIView(_ uiView: Probe, coordinator: ()) { uiView.restore() }

    final class Probe: UIView {
        private weak var scroll: UIScrollView?
        private var originalDelay = true

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { restore() } else { attach() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            attach()
        }

        func attach() {
            guard window != nil else { return }
            var ancestor = superview
            while let view = ancestor {
                if let candidate = view as? UIScrollView, candidate.isScrollEnabled {
                    guard scroll !== candidate else { return }
                    restore()
                    scroll = candidate
                    originalDelay = candidate.delaysContentTouches
                    candidate.delaysContentTouches = false
                    Perf.shared.event("conversation.delaysContentTouches=false")
                    return
                }
                ancestor = view.superview
            }
            restore()
        }

        func restore() {
            if let scroll { scroll.delaysContentTouches = originalDelay }
            scroll = nil
        }
    }
}

private struct ReflectionComposer: View {
    @Bindable var model: ReflectionConversationModel
    @Binding var isVoiceInputActive: Bool
    @Binding var isFocused: Bool
    /// Passed through from the conversation so a recorded follow-up is biased the
    /// same way the initial Reflection was.
    var contextualStrings: [String] = []
    @State private var hasMarkedText = false
    @State private var voiceNotice: String?
    @State private var clearedDraft: ReflectionTextDraft?

    var body: some View {
        VStack(alignment: .leading, spacing: ElsepageSpacing.sm) {
            if model.draft.polishedText != nil {
                Picker("草稿版本", selection: Binding(
                    get: { model.draft.selectedVersion },
                    set: { model.draft.select($0) }
                )) {
                    Text("我的原话").tag(ReflectionTextDraft.Version.original)
                    Text("整理版").tag(ReflectionTextDraft.Version.polished)
                }
                .pickerStyle(.segmented)
            }

            if isVoiceInputActive {
                HStack(spacing: ElsepageSpacing.sm) {
                    Circle().fill(Color.elsepageDanger).frame(width: 8, height: 8)
                    Text("正在聆听，你可以慢慢说完整")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(ElsepageColor.textSecondary)
                }
            } else if let voiceNotice {
                Text(voiceNotice)
                    .font(.footnote)
                    .foregroundStyle(ElsepageColor.textSecondary)
            }

            ReflectionTextEditor(
                text: $model.followUpText,
                placeholder: isVoiceInputActive ? "正在等待你的表达…" : "继续写下你的想法…",
                isEditable: !isVoiceInputActive,
                minimumHeight: ReflectionComposerPolicy.minimumEditorHeight,
                focus: $isFocused,
                markedText: $hasMarkedText
            )
            .frame(maxWidth: .infinity)

            HStack(spacing: ElsepageSpacing.sm) {
                VoiceReflectionControls(
                    editableText: Binding(
                        get: { model.draft.originalText },
                        set: { model.draft.updateOriginalText($0) }
                    ),
                    audioDraftURLs: Binding(
                        get: { model.audioDraftURLs },
                        set: { model.audioDraftURLs = $0 }
                    ),
                    allowsAudioSaving: true,
                    style: .compactComposer,
                    contextualStrings: contextualStrings,
                    onRecordingStart: { model.draft.select(.original) },
                    onRecordingStateChange: { active in
                        isVoiceInputActive = active
                        if active { isFocused = false }
                    },
                    onFailureMessageChange: { voiceNotice = $0 }
                )
                .disabled(hasMarkedText)

                if model.canPolish, !isVoiceInputActive {
                    Button {
                        isFocused = false
                        Task { await model.polishDraft() }
                    } label: {
                        if model.isPolishing {
                            ProgressView().controlSize(.small)
                                .frame(minHeight: 44)
                        } else {
                            Label("整理表达", systemImage: "wand.and.stars")
                                // A11Y-03: 44pt minimum target.
                                .frame(minHeight: 44)
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(hasMarkedText || model.isPolishing)
                }

                if model.draft.canSubmit, !isVoiceInputActive {
                    Menu {
                        Button("清空全文", role: .destructive) {
                            clearedDraft = model.draft
                            model.draft.clear()
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            // A11Y-03: 44pt minimum target.
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.circle)
                    .accessibilityLabel("更多草稿操作")
                }

                Spacer()
                if !isVoiceInputActive { sendButton }
            }

            if let draftURL = model.audioDraftURLs.last {
                ReflectionAudioAttachment(
                    draftURL: draftURL,
                    onDelete: { model.audioDraftURLs = [] }
                )
                .id(draftURL)
            }

            if let clearedDraft {
                HStack {
                    Text("已清空全部内容").font(.footnote).foregroundStyle(ElsepageColor.textSecondary)
                    Spacer()
                    Button("撤销") {
                        model.draft = clearedDraft
                        self.clearedDraft = nil
                    }
                    .font(.footnote.weight(.semibold))
                    // A11Y-03: quiet text button, full-size hit target.
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
            }
        }
        .padding(.vertical, ElsepageSpacing.sm)
        .animation(.snappy(duration: 0.25), value: isVoiceInputActive)
    }

    private var sendButton: some View {
        Button {
            Haptics.followUpSent()
            Task { await model.send() }
        } label: {
            Image(systemName: "arrow.up")
                .font(.body.weight(.semibold))
                // A11Y-03: 44pt minimum target for the primary send control.
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderedProminent)
        .tint(ElsepageColor.accent)
        .foregroundStyle(ElsepageColor.onAccent)
        .buttonBorderShape(.circle)
        .accessibilityLabel("发送")
        .disabled(!ReflectionComposerPolicy.canSend(
            text: model.followUpText,
            isRecording: isVoiceInputActive,
            isResponding: model.isResponding,
            hasMarkedText: hasMarkedText
        ) || model.pendingUserMessage != nil)
    }
}
