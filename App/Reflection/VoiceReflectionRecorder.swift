import AVFAudio
import AppInfrastructure
import Foundation
import Observation
import SpeechCore
import SwiftUI
import UIKit

@MainActor @Observable
final class VoiceReflectionRecorder {
    private let provider: any LiveTranscriptionProvider
    private let audioStore: AudioFileStore
    private var streamTask: Task<Void, Never>?
    private var stopFallbackTask: Task<Void, Never>?
    private var pendingStartID: UUID?

    private(set) var state = VoiceReflectionState()
    private(set) var draftAudioURLs: [URL] = []

    /// Recognition tuning for the next recording. The caller that knows the
    /// reading context sets this before starting; the default reproduces the
    /// pre-existing behavior (zh-CN, no biasing).
    var recognitionConfiguration = SpeechRecognitionConfiguration()

    init(
        provider: (any LiveTranscriptionProvider)? = nil,
        audioStore: AudioFileStore = .live()
    ) {
        self.provider = provider ?? SystemSpeechTranscriptionProvider()
        self.audioStore = audioStore
    }

    var latestTranscript: String { state.transcript }
    var currentAudioLevel: Float {
        state.phase == .recording ? provider.currentAudioLevel : 0
    }

    var isRecording: Bool { state.phase == .recording || state.phase == .stopping }
    var saveAudio: Bool {
        get { state.saveAudio }
        set {
            state.saveAudio = newValue
            if !newValue, !isRecording {
                discardAudioDrafts()
            }
        }
    }

    func start() async {
        guard state.phase == .idle || state.phase == .cancelled || state.phase == .failed || state.phase == .transcriptReady else { return }
        stopFallbackTask?.cancel()
        stopFallbackTask = nil
        let startID = UUID()
        pendingStartID = startID
        defer {
            if pendingStartID == startID { pendingStartID = nil }
        }
        state.apply(.requestRecording)
        let permission = provider.authorizationStatus == .notDetermined
            ? await provider.requestAuthorization()
            : provider.authorizationStatus
        guard pendingStartID == startID, state.phase == .requestingPermission else {
            provider.cancel()
            return
        }
        state.apply(.permissionResolved(permission))
        guard permission == .authorized else { return }
        guard provider.isAvailable else {
            state.apply(.failed(SpeechProviderError.recognitionUnavailable.localizedDescription))
            return
        }

        let previousAudioFileName = state.audioFileName
        var createdDraft: URL?
        do {
            if state.saveAudio {
                let url = try audioStore.newDraftURL(fileExtension: provider.preferredAudioFileExtension)
                createdDraft = url
                draftAudioURLs.append(url)
                try provider.prepareAudioRecording(at: url)
                state.audioFileName = url.lastPathComponent
            } else {
                discardAudioDrafts()
                try provider.prepareAudioRecording(at: nil)
            }
            let stream = try provider.start(configuration: recognitionConfiguration)
            state.apply(.recordingStarted)
            streamTask = Task { [weak self] in
                do {
                    for try await event in stream {
                        guard !Task.isCancelled else { return }
                        self?.state.apply(.transcription(event))
                    }
                    self?.stopFallbackTask?.cancel()
                    self?.stopFallbackTask = nil
                    if self?.state.phase == .stopping, self?.state.hasTranscript == true {
                        self?.state.apply(.transcription(.final(self?.state.transcript ?? "")))
                    }
                } catch is CancellationError {
                    // Explicit cancellation is a normal state and is applied by cancel().
                } catch {
                    self?.state.apply(.failed(error.localizedDescription))
                }
            }
        } catch {
            if let createdDraft {
                audioStore.discardDraft(at: createdDraft)
                draftAudioURLs.removeAll { $0 == createdDraft }
                state.audioFileName = draftAudioURLs.last?.lastPathComponent ?? previousAudioFileName
            }
            state.apply(.failed(error.localizedDescription))
        }
    }

    func stop() {
        guard state.phase == .recording else { return }
        state.apply(.stopRequested)
        provider.stop()
        let transcript = state.transcript
        stopFallbackTask?.cancel()
        stopFallbackTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, let self, self.state.phase == .stopping else { return }
            self.state.apply(.transcription(.final(transcript)))
            self.stopFallbackTask = nil
        }
    }

    func cancel() {
        pendingStartID = nil
        stopFallbackTask?.cancel()
        stopFallbackTask = nil
        streamTask?.cancel()
        streamTask = nil
        provider.cancel()
        state.apply(.cancelled)
        discardAudioDrafts()
    }

    /// Explicitly drops every unsubmitted take when the user turns audio saving
    /// off or abandons the draft.
    func discardAudioDrafts() {
        for url in draftAudioURLs {
            audioStore.discardDraft(at: url)
        }
        draftAudioURLs.removeAll()
        state.audioFileName = nil
    }

    func restoreDraftAudioURLs(_ urls: [URL]) {
        draftAudioURLs = urls
        state.audioFileName = urls.last?.lastPathComponent
    }

    func removeDraftAudio(at url: URL) {
        audioStore.discardDraft(at: url)
        draftAudioURLs.removeAll { $0 == url }
        state.audioFileName = draftAudioURLs.last?.lastPathComponent
    }
}

enum VoiceReflectionControlStyle: Equatable {
    case fullDraft
    case compactComposer
}

struct VoiceReflectionControls: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("voice.saveAudioByDefault") private var saveAudioByDefault = true
    @Binding var editableText: String
    @Binding var audioDraftURLs: [URL]
    /// Conversation follow-ups use speech as an input method only. They do not
    /// expose or persist a message-level audio file.
    var allowsAudioSaving = true
    var style: VoiceReflectionControlStyle = .fullDraft
    /// Short phrases to bias recognition toward (book title, author, subject
    /// terms). Empty by default, so a call site without reading context behaves
    /// exactly as before. See `SpeechRecognitionConfiguration`.
    var contextualStrings: [String] = []
    var canPolish = false
    var onPolish: (() async -> Void)? = nil
    /// Fired once per recording completion so the model can auto-optimize the
    /// transcript (说得乱没关系,AI 把表达理顺)。The model's own guard makes it
    /// a no-op after the first per-draft optimization.
    var onAutoPolish: (() async -> Void)? = nil
    var onRecordingStart: () -> Void = {}
    var onVoiceTranscript: () -> Void = {}
    var onRecordingStateChange: (Bool) -> Void = { _ in }
    var onFailureMessageChange: (String?) -> Void = { _ in }
    @State private var recorder = VoiceReflectionRecorder()
    /// Asked once per appearance, never cached: iOS installs on-device models in
    /// the background, so the answer changes while the app runs. Reopening the
    /// sheet re-checks, which is what makes the feature come back on its own
    /// once the user installs the model.
    @State private var speechAvailability: SpeechRecognitionAvailability = .available
    @State private var textBeforeRecording = ""
    @State private var pressTask: Task<Void, Never>?
    @State private var isHoldingLongPress = false
    @State private var isPolishing = false
    /// A11Y-01: the mic glyph follows Dynamic Type; the disc keeps a fixed,
    /// recognizable size.
    @ScaledMetric(relativeTo: .body) private var fullIconSize: CGFloat = 30
    @ScaledMetric(relativeTo: .body) private var compactIconSize: CGFloat = 17

    /// The configuration this control records with. Availability is asked of the
    /// same value recording uses, so the microphone cannot be offered under one
    /// configuration and start under another.
    private var recognitionConfiguration: SpeechRecognitionConfiguration {
        SpeechRecognitionConfiguration(contextualStrings: contextualStrings)
    }

    var body: some View {
        VStack(spacing: ElsepageSpacing.lg) {
            if style == .fullDraft {
                statusLine
            }
            if speechAvailability.isAvailable {
                micButton
            } else {
                unavailableHint
            }
            if style == .fullDraft, allowsAudioSaving || canPolish {
                HStack(spacing: 12) {
                    if allowsAudioSaving {
                        Toggle("保存音频", isOn: Binding(
                            get: { recorder.saveAudio },
                            set: { recorder.saveAudio = $0 }
                        ))
                        .font(.caption)
                        .toggleStyle(.switch)
                        .accessibilityLabel("保存这段音频")
                    }
                    Spacer()
                    if canPolish, !editableText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button {
                            Task {
                                isPolishing = true
                                await onPolish?()
                                isPolishing = false
                            }
                        } label: {
                            if isPolishing {
                                ProgressView().controlSize(.small)
                                    // A11Y-03: keep the hit target stable while
                                    // the spinner replaces the label.
                                    .frame(minHeight: 44)
                            } else {
                                Label("优化", systemImage: "wand.and.stars")
                                    .frame(minHeight: 44)
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(isPolishing)
                    }
                }
                .disabled(
                    recorder.state.phase == .requestingPermission
                        || recorder.state.phase == .stopping
                        || recorder.isRecording
                )
            }
            if style == .fullDraft,
               allowsAudioSaving,
               let draftURL = recorder.draftAudioURLs.last {
                ReflectionAudioAttachment(
                    draftURL: draftURL,
                    onDelete: { recorder.removeDraftAudio(at: draftURL) }
                )
                .id(draftURL)
            }
        }
        .frame(maxWidth: style == .fullDraft ? .infinity : nil)
        .task {
            // Once per appearance; see `speechAvailability`.
            speechAvailability = recognitionConfiguration.availability
        }
        .onChange(of: recorder.latestTranscript) { _, transcript in
            let prefix = textBeforeRecording.trimmingCharacters(in: .whitespacesAndNewlines)
            editableText = transcript.isEmpty ? textBeforeRecording : [prefix, transcript].filter { !$0.isEmpty }.joined(separator: "\n\n")
            if !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                onVoiceTranscript()
            }
        }
        .onChange(of: recorder.draftAudioURLs) { _, urls in
            audioDraftURLs = allowsAudioSaving ? urls : []
        }
        .onChange(of: audioDraftURLs) { _, urls in
            if urls.isEmpty, !recorder.draftAudioURLs.isEmpty, !recorder.isRecording {
                recorder.discardAudioDrafts()
            }
        }
        .onChange(of: recorder.state.failureMessage) { _, message in
            onFailureMessageChange(message)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active, recorder.isRecording {
                recorder.stop()
            }
        }
        .onChange(of: recorder.state.phase) { _, phase in
            onRecordingStateChange(
                phase == .requestingPermission || phase == .recording || phase == .stopping
            )
            if phase == .transcriptReady {
                Task { await onAutoPolish?() }
            }
        }
        .onAppear {
            if allowsAudioSaving {
                recorder.saveAudio = saveAudioByDefault
            } else {
                recorder.saveAudio = false
                audioDraftURLs = []
            }
        }
        .onDisappear {
            recorder.cancel()
            onRecordingStateChange(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("语音感想")
    }

    @ViewBuilder private var statusLine: some View {
        if recorder.state.phase == .requestingPermission {
            ProgressView("正在请求权限…")
                .font(.footnote)
        } else if let failure = recorder.state.failureMessage {
            Text(failure).font(.footnote).foregroundStyle(ElsepageColor.textSecondary)
        } else if recorder.isRecording {
            Text("正在转写…点击或松手结束")
                .font(.footnote)
                .foregroundStyle(ElsepageColor.textSecondary)
        } else if recorder.state.hasTranscript {
            Text("已转写，可继续编辑或续录")
                .font(.footnote)
                .foregroundStyle(ElsepageColor.textSecondary)
        }
    }

    /// Prominent bottom-center mic button. Both default interactions work:
    /// tap to start / tap to stop, and hold to start / release to stop.
    private var micButton: some View {
        // A11Y-03: both variants keep the 44pt minimum tap target.
        let size: CGFloat = style == .compactComposer ? 44 : 76
        let iconSize: CGFloat = style == .compactComposer ? compactIconSize : fullIconSize
        return ZStack {
            Circle()
                .fill(recorder.isRecording ? Color.elsepageDanger.opacity(0.12) : Color.elsepageInteractive.opacity(0.10))
                .frame(width: size, height: size)
                .overlay(
                    Circle().strokeBorder(recorder.isRecording ? Color.elsepageDanger : Color.elsepageInteractive, lineWidth: 2)
                )
            Image(systemName: recorder.isRecording ? "stop.fill" : "mic.fill")
                .font(.system(size: iconSize))
                .foregroundStyle(recorder.isRecording ? Color.elsepageDanger : Color.elsepageInteractive)
                .accessibilityHidden(true)
        }
        .scaleEffect(recorder.isRecording ? 1.1 : 1.0)
        .animation(.snappy(duration: 0.2), value: recorder.isRecording)
        .contentShape(Circle())
        // A11Y-02: the mic drives a gesture, not a Button, so the traits and
        // state must be explicit for VoiceOver.
        .accessibilityLabel(recorder.isRecording ? "结束录音" : "开始语音输入")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("轻点开始或结束录音，也可以长按说话、松手结束")
        .accessibilityValue(recorder.isRecording ? "正在转写" : "")
        .accessibilityRespondsToUserInteraction(true)
        .gesture(recordingGesture)
    }

    private var recordingGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                // A deliberate scroll that starts on the button cancels the pending press.
                guard abs(value.translation.width) < 20, abs(value.translation.height) < 20 else {
                    pressTask?.cancel()
                    pressTask = nil
                    return
                }
                guard pressTask == nil else { return }
                pressTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled else { return }
                    isHoldingLongPress = true
                    haptic()
                    if !recorder.isRecording {
                        beginRecording()
                    }
                }
            }
            .onEnded { _ in
                let wasLongPress = isHoldingLongPress
                pressTask?.cancel()
                pressTask = nil
                isHoldingLongPress = false
                if wasLongPress {
                    if recorder.isRecording { recorder.stop() }
                    haptic()
                } else if recorder.isRecording {
                    recorder.stop()
                } else {
                    beginRecording()
                }
            }
    }

    /// Stands where the microphone would be.
    ///
    /// Hiding the control silently was rejected: the missing model is a one-time
    /// setting the user *can* install, so going quiet would turn "unavailable
    /// right now" into "never existed" and leave no way to find out otherwise.
    /// Text input remains, so nothing is blocked — only one input method is.
    private var unavailableHint: some View {
        Text(speechAvailability.message ?? "")
            .font(.footnote)
            .foregroundStyle(ElsepageColor.textSecondary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func beginRecording() {
        onRecordingStart()
        if !allowsAudioSaving {
            recorder.saveAudio = false
            recorder.discardAudioDrafts()
            audioDraftURLs = []
        }
        textBeforeRecording = editableText
        // Built here rather than at construction: the reading context is known by
        // the caller, and this control is reused where there is none.
        recorder.recognitionConfiguration = recognitionConfiguration
        Task { await recorder.start() }
    }

    private func haptic() {
        Haptics.recordingPress()
    }
}


@MainActor @Observable
final class ReflectionAudioPlayerModel {
    enum Source: Equatable {
        case saved(fileName: String)
        case draft(URL)
    }

    private let source: Source
    private let audioStore: AudioFileStore
    private var player: AVAudioPlayer?
    private var ticker: Task<Void, Never>?

    private(set) var isPlaying = false
    private(set) var currentTime: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var metadata: AudioFileMetadata?
    private(set) var waveform: AudioWaveform?
    private(set) var isWaveformLoading = false
    private(set) var errorMessage: String?

    init(source: Source, audioStore: AudioFileStore = .live()) {
        self.source = source
        self.audioStore = audioStore
    }

    private func resolvedSource() throws -> (url: URL, fileName: String) {
        switch source {
        case .saved(let fileName):
            return (try audioStore.url(for: fileName), fileName)
        case .draft(let url):
            return (url, url.lastPathComponent)
        }
    }

    func prepare() {
        guard player == nil else { return }
        do {
            let url = try resolvedSource().url
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw AudioFileStoreError.missingDraft
            }
            let player = try AVAudioPlayer(contentsOf: url)
            player.prepareToPlay()
            self.player = player
            duration = max(0, player.duration)
            errorMessage = nil
        } catch {
            errorMessage = "录音文件暂不可用。"
        }
    }

    func loadMetadata() async {
        guard let resolved = try? resolvedSource() else { return }
        guard let metadata = try? await audioStore.metadata(
            forDraftURL: resolved.url,
            fileName: resolved.fileName
        ) else { return }
        self.metadata = metadata
        isWaveformLoading = true
        defer { isWaveformLoading = false }
        waveform = try? await AudioWaveformStore.shared.waveform(
            for: resolved.url,
            cacheKey: metadata.checksum
        )
    }

    func togglePlayback() {
        if isPlaying {
            pause()
            return
        }
        prepare()
        guard let player, errorMessage == nil else { return }
        if duration > 0, currentTime >= duration - 0.05 {
            currentTime = 0
            player.currentTime = 0
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try session.setActive(true)
            player.play()
            isPlaying = true
            startTicker()
        } catch {
            errorMessage = "录音暂时无法播放。"
        }
    }

    func pause() {
        player?.pause()
        isPlaying = false
        stopTicker()
    }

    func seek(to time: TimeInterval) {
        prepare()
        guard let player, errorMessage == nil, duration > 0 else { return }
        let clamped = min(max(0, time), duration)
        player.currentTime = clamped
        currentTime = clamped
    }

    func stop() {
        stopTicker()
        player?.stop()
        player = nil
        isPlaying = false
        currentTime = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func startTicker() {
        stopTicker()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled, let self, let player = self.player else { return }
                self.currentTime = player.currentTime
                guard player.isPlaying else {
                    self.isPlaying = false
                    if self.duration > 0 {
                        self.currentTime = self.duration
                    }
                    self.stopTicker()
                    return
                }
            }
        }
    }

    private func stopTicker() {
        ticker?.cancel()
        ticker = nil
    }
}

/// Compact playback surface for an audio file that belongs to a saved
/// Reflection. Missing files degrade to text without interrupting the thread.
@MainActor
struct ReflectionAudioAttachment: View {
    let onDelete: (() -> Void)?

    @State private var model: ReflectionAudioPlayerModel
    @State private var scrubTime: TimeInterval = 0
    @State private var isScrubbing = false
    @State private var wasPlayingBeforeScrub = false

    init(fileName: String, onDelete: (() -> Void)? = nil) {
        self.onDelete = onDelete
        _model = State(initialValue: ReflectionAudioPlayerModel(source: .saved(fileName: fileName)))
    }

    init(draftURL: URL, onDelete: (() -> Void)? = nil) {
        self.onDelete = onDelete
        _model = State(initialValue: ReflectionAudioPlayerModel(source: .draft(draftURL)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ElsepageSpacing.xs) {
            HStack(spacing: ElsepageSpacing.sm) {
                Button {
                    model.togglePlayback()
                } label: {
                    Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel(model.isPlaying ? "暂停录音" : "播放录音")

                Text(Self.timeText(model.currentTime))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(ElsepageColor.textSecondary)
                    .frame(width: 38, alignment: .trailing)

                if let waveform = model.waveform, !waveform.peaks.isEmpty {
                    WaveformScrubber(
                        peaks: waveform.peaks,
                        progress: model.duration > 0
                            ? (isScrubbing ? scrubTime : model.currentTime) / model.duration
                            : 0,
                        currentTime: isScrubbing ? scrubTime : model.currentTime,
                        duration: model.duration,
                        onChanged: handleWaveformChanged,
                        onEnded: handleWaveformEnded
                    )
                    .frame(height: 36)
                } else {
                    Slider(
                        value: Binding(
                            get: { isScrubbing ? scrubTime : model.currentTime },
                            set: { scrubTime = $0 }
                        ),
                        in: 0...max(model.duration, 0.1),
                        onEditingChanged: handleScrub
                    )
                    .disabled(model.duration <= 0 || model.errorMessage != nil)
                    .accessibilityLabel("录音进度")
                    .accessibilityValue(Self.timeText(isScrubbing ? scrubTime : model.currentTime))
                }

                Text(Self.timeText(model.duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(ElsepageColor.textSecondary)
                    .frame(width: 38, alignment: .leading)

                if let onDelete {
                    Menu {
                        Button("删除录音", role: .destructive) {
                            model.stop()
                            onDelete()
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("录音管理")
                }
            }

            HStack(spacing: ElsepageSpacing.xs) {
                Image(systemName: "waveform")
                Text(Self.audioLabel(model.metadata))
            }
            .font(.caption)
            .foregroundStyle(ElsepageColor.textSecondary)

            if let errorMessage = model.errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(ElsepageColor.textSecondary)
            }
        }
        .task {
            model.prepare()
            await model.loadMetadata()
        }
        .onChange(of: model.currentTime) { _, value in
            if !isScrubbing { scrubTime = value }
        }
        .onDisappear { model.stop() }
    }

    private func handleScrub(_ editing: Bool) {
        if editing {
            wasPlayingBeforeScrub = model.isPlaying
            model.pause()
            scrubTime = model.currentTime
        } else {
            model.seek(to: scrubTime)
            if wasPlayingBeforeScrub {
                model.togglePlayback()
            }
            wasPlayingBeforeScrub = false
        }
    }

    private func handleWaveformChanged(_ normalized: Double) {
        guard model.duration > 0 else { return }
        if !isScrubbing {
            isScrubbing = true
            wasPlayingBeforeScrub = model.isPlaying
            model.pause()
        }
        scrubTime = min(max(0, normalized), 1) * model.duration
    }

    private func handleWaveformEnded() {
        guard isScrubbing else { return }
        model.seek(to: scrubTime)
        if wasPlayingBeforeScrub {
            model.togglePlayback()
        }
        wasPlayingBeforeScrub = false
        isScrubbing = false
    }

    private static func audioLabel(_ metadata: AudioFileMetadata?) -> String {
        guard let metadata else { return "原始录音" }
        let size = ByteCountFormatter.string(fromByteCount: metadata.byteSize, countStyle: .file)
        return "原始录音 · \(size)"
    }

    private static func timeText(_ time: TimeInterval) -> String {
        guard time.isFinite, time > 0 else { return "0:00" }
        let seconds = Int(time.rounded(.down))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}


@MainActor
private struct WaveformScrubber: View {
    let peaks: [Float]
    let progress: Double
    let currentTime: TimeInterval
    let duration: TimeInterval
    let onChanged: (Double) -> Void
    let onEnded: () -> Void

    var body: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                let count = peaks.count
                guard count > 0, size.width > 0, size.height > 0 else { return }
                let slot = size.width / CGFloat(count)
                let barWidth = max(1, slot * 0.56)
                let centerY = size.height / 2
                var played = Path()
                var remaining = Path()

                for index in 0..<count {
                    let height = max(2, CGFloat(peaks[index]) * (size.height - 6))
                    let x = CGFloat(index) * slot + (slot - barWidth) / 2
                    let rect = CGRect(
                        x: x,
                        y: centerY - height / 2,
                        width: barWidth,
                        height: height
                    )
                    if Double(index + 1) / Double(count) <= progress {
                        played.addRect(rect)
                    } else {
                        remaining.addRect(rect)
                    }
                }
                context.fill(remaining, with: .color(ElsepageColor.border))
                context.fill(played, with: .color(Color.elsepageInteractive))

                let playheadX = min(max(0, progress), 1) * size.width
                let playhead = Path(CGRect(x: playheadX - 0.75, y: 2, width: 1.5, height: size.height - 4))
                context.fill(playhead, with: .color(Color.elsepageInteractive))
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard geometry.size.width > 0 else { return }
                        onChanged(Double(value.location.x / geometry.size.width))
                    }
                    .onEnded { _ in onEnded() }
            )
        }
        .accessibilityElement()
        .accessibilityLabel("录音波形")
        .accessibilityValue("\(Self.timeText(currentTime)) / \(Self.timeText(duration))")
        .accessibilityAdjustableAction { direction in
            guard duration > 0 else { return }
            let step = min(max(duration * 0.05, 5), 30)
            let target: TimeInterval
            switch direction {
            case .increment: target = min(duration, currentTime + step)
            case .decrement: target = max(0, currentTime - step)
            @unknown default: return
            }
            onChanged(target / duration)
            onEnded()
        }
    }

    private static func timeText(_ time: TimeInterval) -> String {
        guard time.isFinite, time > 0 else { return "0:00" }
        let seconds = Int(time.rounded(.down))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}
