import AppInfrastructure
import ReaderCore
import ReflectionCore
import SwiftUI
import UIKit

/// Zero-drawer ambient voice listening surface (PRD v0.5 F5.1 / §21.16).
///
/// Top of screen stays completely open and touch-transparent. Below the book
/// page, a short feather dissolves text into a 100% solid paper band housing
/// intertwined AI listening ribbons and pure-icon controls — so no underlying
/// text ever leaks behind the controls or bottom display corners.
struct ReaderAmbientVoiceOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let themeBackground: Color
    let progress: Double
    let audioLevel: Float
    let echoText: String
    let onCancel: () -> Void
    let onConfirm: () -> Void
    let onSwitchToKeyboard: () -> Void

    var body: some View {
        ZStack(alignment: .bottom) {
            // Solid paper stage with a soft top feather so it reads as part of
            // the page itself rather than a translucent ad bar floating on top.
            VStack(spacing: 0) {
                LinearGradient(
                    stops: [
                        .init(color: themeBackground.opacity(0), location: 0),
                        .init(color: themeBackground.opacity(0.65), location: 0.55),
                        .init(color: themeBackground, location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 44)
                .allowsHitTesting(false)

                VStack(spacing: ElsepageSpacing.xs) {
                    if !echoText.isEmpty {
                        Button(action: onConfirm) {
                            Text(echoText)
                                .font(ElsepageFont.subheadline)
                                .foregroundStyle(ElsepageColor.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.head)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .mask(
                                    LinearGradient(
                                        stops: [
                                            .init(color: .clear, location: 0),
                                            .init(color: .black, location: 0.14),
                                            .init(color: .black, location: 1),
                                        ],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, ElsepageSpacing.page)
                        .padding(.top, ElsepageSpacing.xs)
                        .accessibilityLabel("正在聆听：\(echoText)")
                        .transition(.opacity)
                    }

                    // Intertwined Siri-like AI ribbons spanning edge to edge.
                    // Tapping the ribbon band finishes recording immediately.
                    Button(action: onConfirm) {
                        AnimatableVoiceWave(
                            level: Double(min(1, max(0, audioLevel))),
                            reduceMotion: reduceMotion
                        )
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .animation(.easeOut(duration: 0.16), value: audioLevel)
                    .accessibilityLabel("说完这段并查看文字")

                    // Pure-icon control row tucked cleanly under the ribbons.
                    HStack {
                        Button(action: onCancel) {
                            Image(systemName: "xmark")
                                .font(.system(size: 16, weight: .regular))
                                .foregroundStyle(ElsepageColor.textSecondary)
                                .frame(width: ElsepageSpacing.touchTarget, height: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("取消这次语音")

                        Spacer(minLength: ElsepageSpacing.lg)

                        Button(action: onConfirm) {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(ElsepageColor.accent)
                                .frame(width: 56, height: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("结束语音")

                        Spacer(minLength: ElsepageSpacing.lg)

                        Button(action: onSwitchToKeyboard) {
                            Image(systemName: "keyboard")
                                .font(.system(size: 16, weight: .regular))
                                .foregroundStyle(ElsepageColor.textSecondary)
                                .frame(width: ElsepageSpacing.touchTarget, height: 36)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("切换为文字输入")
                    }
                    .padding(.horizontal, ElsepageSpacing.page)

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Rectangle()
                                .fill(ElsepageColor.border.opacity(0.75))
                            Rectangle()
                                .fill(ElsepageColor.accent.opacity(0.75))
                                .frame(width: max(2, geo.size.width * min(1, max(0, progress))))
                        }
                    }
                    .frame(height: 2)
                    .padding(.horizontal, ElsepageSpacing.page)
                    .padding(.bottom, ElsepageSpacing.xs)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity)
                .background(themeBackground.ignoresSafeArea(edges: [.bottom, .horizontal]))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(.easeOut(duration: 0.18), value: echoText.isEmpty)
    }
}

/// Bridges SwiftUI's animation interpolation for `audioLevel` into the live
/// 60fps `Canvas` ribbon renderer without mutating state during draw.
private struct AnimatableVoiceWave: View, @MainActor Animatable {
    var level: Double
    let reduceMotion: Bool

    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    var body: some View {
        IntertwinedVoiceRibbons(audioLevel: level, reduceMotion: reduceMotion)
    }
}

/// Four intertwined, tapered sine ribbons in a restrained tonal palette
/// (pine accent + muted neutral ink) inspired by classic Siri listening waves
/// and fountain-pen ink flowing across cotton paper.
private struct IntertwinedVoiceRibbons: View {
    let audioLevel: Double
    let reduceMotion: Bool

    private struct RibbonSpec {
        let frequency: Double
        let speed: Double
        let phase: Double
        let amplitudeWeight: Double
        let lineWidth: Double
        let opacity: Double
        let usesSecondaryInk: Bool
    }

    private static let ribbons: [RibbonSpec] = [
        RibbonSpec(frequency: 1.85, speed: 1.9, phase: 0.0, amplitudeWeight: 1.00, lineWidth: 2.0, opacity: 0.85, usesSecondaryInk: false),
        RibbonSpec(frequency: 2.55, speed: -1.45, phase: 1.9, amplitudeWeight: 0.78, lineWidth: 1.6, opacity: 0.52, usesSecondaryInk: false),
        RibbonSpec(frequency: 1.35, speed: 1.25, phase: 3.4, amplitudeWeight: 0.90, lineWidth: 1.5, opacity: 0.34, usesSecondaryInk: true),
        RibbonSpec(frequency: 3.10, speed: -2.20, phase: 4.8, amplitudeWeight: 0.62, lineWidth: 1.2, opacity: 0.28, usesSecondaryInk: false),
    ]

    var body: some View {
        let accent = ElsepageColor.accent
        let ink = ElsepageColor.textPrimary

        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: reduceMotion)) { context in
            let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            let energy = min(1, max(0, audioLevel))

            Canvas { graphicsContext, size in
                let width = size.width
                let midY = size.height / 2
                let maxHalfHeight = max(4, midY - 3)
                let baseAmplitude = 6.5 + energy * (maxHalfHeight - 6.5)
                let steps = max(64, Int(width / 3))

                // Soft translucent inner wash between the two primary strands.
                var washPath = Path()
                for i in 0...steps {
                    let u = Double(i) / Double(steps)
                    let envelope = pow(sin(u * .pi), 1.6)
                    let primary = Self.ribbons[0]
                    let y = midY + sin(u * .pi * 2 * primary.frequency + t * primary.speed + primary.phase)
                        * baseAmplitude * primary.amplitudeWeight * envelope
                    let pt = CGPoint(x: u * width, y: y)
                    if i == 0 { washPath.move(to: pt) } else { washPath.addLine(to: pt) }
                }
                for i in stride(from: steps, through: 0, by: -1) {
                    let u = Double(i) / Double(steps)
                    let envelope = pow(sin(u * .pi), 1.6)
                    let secondary = Self.ribbons[1]
                    let y = midY + sin(u * .pi * 2 * secondary.frequency + t * secondary.speed + secondary.phase)
                        * baseAmplitude * secondary.amplitudeWeight * envelope
                    washPath.addLine(to: CGPoint(x: u * width, y: y))
                }
                washPath.closeSubpath()
                graphicsContext.fill(washPath, with: .color(accent.opacity(0.08 + energy * 0.12)))

                // Draw intertwined ribbon strokes.
                for ribbon in Self.ribbons {
                    var path = Path()
                    for i in 0...steps {
                        let u = Double(i) / Double(steps)
                        let envelope = pow(sin(u * .pi), 1.6)
                        let wave = sin(u * .pi * 2 * ribbon.frequency + t * ribbon.speed + ribbon.phase)
                            + 0.25 * sin(u * .pi * 2 * (ribbon.frequency * 1.9) - t * ribbon.speed * 0.7)
                        let y = midY + (wave / 1.25) * baseAmplitude * ribbon.amplitudeWeight * envelope
                        let pt = CGPoint(x: u * width, y: y)
                        if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                    }
                    let strokeColor = (ribbon.usesSecondaryInk ? ink : accent)
                        .opacity(min(1, ribbon.opacity * (0.85 + energy * 0.3)))
                    graphicsContext.stroke(
                        path,
                        with: .color(strokeColor),
                        style: StrokeStyle(lineWidth: ribbon.lineWidth, lineCap: .round, lineJoin: .round)
                    )
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Minimalist non-modal 6-detent reflection drawer with mechanical haptic ticks.
///
/// Only the grabber, the user's own words, and at most 3 universal icons
/// (`trash`, `mic`, `arrow.up`) plus a numeric anchor (`↗ 42%`). Zero redundant
/// Chinese button labels, zero secondary menus, zero decorative pills.
struct ReaderReflectionDrawerOverlay: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Bindable var readerModel: ReaderModel
    @Bindable var reflection: SessionReflectionModel
    let themeBackground: Color
    let onSaved: (Reflection) -> Void
    let onRevealSource: (AgentResponseEvidence) -> Void
    let onRevealLocator: (BookLocator) -> Void

    @State private var isDragging = false
    @State private var dragStartHeight: Double = 0
    @State private var dragStartDetent: ReflectionDrawerDetent = .compact35
    @State private var liveDragHeight: Double = 0
    @State private var lastTickDetent: ReflectionDrawerDetent = .compact35
    @State private var keyboardOverlap: Double = 0
    @State private var isEditorFocused = false
    @State private var hasMarkedText = false
    @State private var showsClearConfirmation = false

    private var hasDraftContent: Bool {
        !reflection.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !reflection.audioDraftURLs.isEmpty
    }

    var body: some View {
        GeometryReader { proxy in
            let containerHeight = max(1, Double(proxy.size.height))
            let layout = ReflectionDrawerLayout(
                containerHeight: containerHeight,
                keyboardHeight: keyboardOverlap,
                collapsedHeight: 84
            )
            let activeDetent = layout.normalizedDetent(for: readerModel.reflectionDrawerDetent)
            let settledHeight = layout.panelHeight(for: activeDetent)
            let rawHeight = isDragging ? liveDragHeight : settledHeight
            let minVisibleHeight = layout.isKeyboardVisible ? layout.panelHeight(for: .compact35) : layout.collapsedHeight
            let visualHeight = max(minVisibleHeight, rawHeight)
            let dismissSlideOffset = (!layout.isKeyboardVisible && rawHeight < minVisibleHeight)
                ? (minVisibleHeight - rawHeight)
                : 0
            let bottomSafeInset = proxy.safeAreaInsets.bottom > 0
                ? proxy.safeAreaInsets.bottom
                : Self.keyWindowBottomSafeInset
            let bottomExtension = layout.isKeyboardVisible ? 0 : bottomSafeInset

            ZStack(alignment: .bottom) {
                drawerBody(layout: layout, activeDetent: activeDetent, panelHeight: visualHeight)
                    .frame(maxWidth: .infinity)
                    .frame(height: CGFloat(max(48, visualHeight)))
                    .padding(.bottom, bottomExtension)
                    .frame(height: CGFloat(max(48, visualHeight)) + bottomExtension, alignment: .top)
                    .background(themeBackground)
                    .clipShape(
                        UnevenRoundedRectangle(
                            topLeadingRadius: ElsepageRadius.sheet,
                            bottomLeadingRadius: 0,
                            bottomTrailingRadius: 0,
                            topTrailingRadius: ElsepageRadius.sheet,
                            style: .continuous
                        )
                    )
                    .overlay(alignment: .top) {
                        UnevenRoundedRectangle(
                            topLeadingRadius: ElsepageRadius.sheet,
                            bottomLeadingRadius: 0,
                            bottomTrailingRadius: 0,
                            topTrailingRadius: ElsepageRadius.sheet,
                            style: .continuous
                        )
                        .stroke(ElsepageColor.border, lineWidth: ElsepageBorder.hairline)
                        .padding(.bottom, -2)
                        .allowsHitTesting(false)
                    }
                    .shadow(color: .black.opacity(0.06), radius: 10, y: -2)
                    .offset(y: CGFloat(dismissSlideOffset))
                    .padding(.bottom, layout.isKeyboardVisible ? CGFloat(keyboardOverlap) : -bottomExtension)
                    .animation(
                        isDragging
                            ? nil
                            : (reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)),
                        value: rawHeight
                    )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { notification in
                updateKeyboardOverlap(from: notification, containerBottomSafeInset: proxy.safeAreaInsets.bottom)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
                    keyboardOverlap = 0
                }
            }
            .onChange(of: readerModel.reflectionFocusRequested, initial: true) { _, requested in
                if requested, reflection.reflection == nil {
                    isEditorFocused = true
                    readerModel.reflectionFocusRequested = false
                }
            }
            .onChange(of: isEditorFocused) { _, focused in
                if focused {
                    let nextLayout = ReflectionDrawerLayout(
                        containerHeight: containerHeight,
                        keyboardHeight: max(keyboardOverlap, 260)
                    )
                    let target = nextLayout.normalizedDetent(for: readerModel.reflectionDrawerDetent)
                    if target != readerModel.reflectionDrawerDetent {
                        readerModel.reflectionDrawerDetent = target
                    }
                }
            }
            .confirmationDialog(
                "清空？",
                isPresented: $showsClearConfirmation,
                titleVisibility: .visible
            ) {
                Button("取消", role: .cancel) {}
                Button("清空", role: .destructive) {
                    isEditorFocused = false
                    readerModel.discardReflectionDraft()
                }
            }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }

    @ViewBuilder
    private func drawerBody(
        layout: ReflectionDrawerLayout,
        activeDetent: ReflectionDrawerDetent,
        panelHeight: Double
    ) -> some View {
        VStack(spacing: 0) {
            handleHeader(layout: layout, activeDetent: activeDetent, panelHeight: panelHeight)

            if activeDetent == .collapsed && !isDragging {
                collapsedBar
                    .simultaneousGesture(
                        drawerDragGesture(layout: layout, currentDetent: activeDetent, currentHeight: panelHeight)
                    )
            } else if reflection.reflection == nil {
                editorContent(layout: layout)
            } else if let conversation = reflection.conversation {
                conversationContent(conversation: conversation)
            }
        }
    }

    /// Grabber only. Optional tiny status icon appears solely when AI polish
    /// is running/ready or when closing a saved conversation.
    private func handleHeader(
        layout: ReflectionDrawerLayout,
        activeDetent: ReflectionDrawerDetent,
        panelHeight: Double
    ) -> some View {
        ZStack {
            Capsule()
                .fill(ElsepageColor.textTertiary.opacity(0.35))
                .frame(width: 36, height: 4)
                .accessibilityHidden(true)

            if activeDetent != .collapsed || isDragging {
                HStack {
                    Spacer()
                    if reflection.reflection != nil {
                        Button {
                            isEditorFocused = false
                            readerModel.dismissCompletedReflectionDrawer()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 14, weight: .regular))
                                .foregroundStyle(ElsepageColor.textSecondary)
                                .frame(width: ElsepageSpacing.touchTarget, height: 32)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("关闭")
                    } else if readerModel.isAwaitingVoiceFinal || reflection.isOptimizing {
                        ProgressView()
                            .controlSize(.mini)
                            .frame(width: ElsepageSpacing.touchTarget, height: 32)
                    } else if reflection.optimizedText != nil {
                        Button {
                            if reflection.showingOptimized { reflection.showRaw() } else { reflection.showOptimized() }
                        } label: {
                            Image(systemName: reflection.showingOptimized ? "sparkles" : "text.alignleft")
                                .font(.system(size: 14, weight: .regular))
                                .foregroundStyle(
                                    reflection.showingOptimized ? ElsepageColor.accent : ElsepageColor.textTertiary
                                )
                                .frame(width: ElsepageSpacing.touchTarget, height: 32)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(reflection.showingOptimized ? "切换回原话" : "切换到 AI 理顺版")
                    }
                }
                .padding(.trailing, ElsepageSpacing.xs)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 32)
        .contentShape(Rectangle())
        .gesture(drawerDragGesture(layout: layout, currentDetent: activeDetent, currentHeight: panelHeight))
        .accessibilityElement(children: .contain)
        .accessibilityHint("上下拖动切换抽屉高度，滑到底部可收起")
    }

    private var collapsedBar: some View {
        HStack(spacing: ElsepageSpacing.md) {
            Button {
                Haptics.drawerDetentTick()
                readerModel.expandReflectionDrawerFromCollapsed()
            } label: {
                Text(collapsedPreview)
                    .font(ElsepageFont.subheadline)
                    .foregroundStyle(hasDraftContent || reflection.reflection != nil ? ElsepageColor.textPrimary : ElsepageColor.textTertiary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("展开抽屉")

            if reflection.reflection == nil {
                Button {
                    Task { await readerModel.resumeVoiceReflection() }
                } label: {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(ElsepageColor.textPrimary)
                        .frame(width: ElsepageSpacing.touchTarget, height: ElsepageSpacing.touchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("继续语音输入")
            }

            Button {
                readerModel.hideReflectionDrawer()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(ElsepageColor.textSecondary)
                    .frame(width: ElsepageSpacing.touchTarget, height: ElsepageSpacing.touchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("收起并隐藏抽屉")
        }
        .padding(.horizontal, ElsepageSpacing.page)
        .padding(.bottom, ElsepageSpacing.xs)
    }

    private var collapsedPreview: String {
        let trimmed = reflection.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "…" : trimmed
    }

    private func editorContent(layout: ReflectionDrawerLayout) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: ElsepageSpacing.sm) {
                    if let notice = readerModel.reflectionStatusNotice {
                        Text(notice)
                            .font(.caption)
                            .foregroundStyle(ElsepageColor.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    ReflectionTextEditor(
                        text: $reflection.text,
                        placeholder: "…",
                        minimumHeight: layout.isKeyboardVisible ? 68 : 96,
                        focus: $isEditorFocused,
                        markedText: $hasMarkedText
                    )
                    .animation(.easeInOut(duration: 0.2), value: reflection.showingOptimized)
                    .accessibilityLabel("本次想法正文")
                }
                .padding(.horizontal, ElsepageSpacing.page)
                .padding(.vertical, ElsepageSpacing.sm)
            }
            .scrollDismissesKeyboard(.interactively)

            editorToolbar
        }
    }

    /// Single flat icon row: `[trash]`   `↗ 42%`   `[mic]` `[arrow.up]`.
    private var editorToolbar: some View {
        HStack(spacing: ElsepageSpacing.sm) {
            if hasDraftContent {
                Button {
                    isEditorFocused = false
                    showsClearConfirmation = true
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(ElsepageColor.textSecondary)
                        .frame(width: ElsepageSpacing.touchTarget, height: ElsepageSpacing.touchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空草稿")
            }

            if let snapshot = readerModel.reflectionAnchorSnapshot {
                Button {
                    isEditorFocused = false
                    onRevealLocator(snapshot.primary)
                } label: {
                    Text(readerModel.compactAnchorLabel(for: snapshot))
                        .font(ElsepageFont.studyMeta)
                        .foregroundStyle(ElsepageColor.textTertiary)
                        .lineLimit(1)
                        .frame(minHeight: ElsepageSpacing.touchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("跳转到\(readerModel.anchorLabel(for: snapshot.primary))")
            }

            Spacer(minLength: ElsepageSpacing.sm)

            Button {
                isEditorFocused = false
                Task { await readerModel.resumeVoiceReflection() }
            } label: {
                Image(systemName: "mic.fill")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(ElsepageColor.textPrimary)
                    .frame(width: ElsepageSpacing.touchTarget, height: ElsepageSpacing.touchTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("继续语音输入")

            Button {
                isEditorFocused = false
                readerModel.prepareReflectionForSubmission()
                Task {
                    if let saved = await reflection.submit() {
                        onSaved(saved)
                        if readerModel.reflectionDrawerDetent < .half55 {
                            readerModel.reflectionDrawerDetent = .expanded75
                        }
                        await reflection.requestAgentReply()
                    }
                }
            } label: {
                Group {
                    if reflection.state == .saving {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 18, weight: .semibold))
                    }
                }
                .foregroundStyle(
                    reflection.canSubmit && !readerModel.isAwaitingVoiceFinal
                        ? ElsepageColor.accent
                        : ElsepageColor.textTertiary.opacity(0.45)
                )
                .frame(width: ElsepageSpacing.touchTarget, height: ElsepageSpacing.touchTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!reflection.canSubmit || readerModel.isAwaitingVoiceFinal)
            .accessibilityLabel("保存并邀请页外回应")
        }
        .padding(.horizontal, ElsepageSpacing.sm)
        .padding(.bottom, ElsepageSpacing.xs)
        .background(themeBackground)
    }

    private func conversationContent(conversation: ReflectionConversationModel) -> some View {
        ReflectionConversationView(
            model: conversation,
            header: nil,
            openCitation: { evidence in onRevealSource(evidence) },
            contextualStrings: speechContextualStrings(
                for: reflection.book,
                highlightTexts: reflection.highlightTexts
            ),
            onConversationDeleted: { readerModel.dismissCompletedReflectionDrawer() }
        )
    }

    private func drawerDragGesture(
        layout: ReflectionDrawerLayout,
        currentDetent: ReflectionDrawerDetent,
        currentHeight: Double
    ) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { value in
                if !isDragging {
                    isDragging = true
                    dragStartHeight = currentHeight
                    dragStartDetent = currentDetent
                    lastTickDetent = currentDetent
                    Haptics.prepareDrawerDetentTick()
                }
                let raw = dragStartHeight - Double(value.translation.height)
                let bounds = layout.dragBounds
                if raw < bounds.lowerBound {
                    liveDragHeight = layout.isKeyboardVisible
                        ? bounds.lowerBound - (bounds.lowerBound - raw) * 0.22
                        : raw
                } else if raw > bounds.upperBound {
                    liveDragHeight = bounds.upperBound + (raw - bounds.upperBound) * 0.22
                } else {
                    liveDragHeight = raw
                }

                if raw >= bounds.lowerBound,
                   let tick = layout.crossedTickDetent(
                       forHeight: liveDragHeight,
                       lastTickDetent: lastTickDetent
                   ) {
                    lastTickDetent = tick
                    Haptics.drawerDetentTick()
                }
            }
            .onEnded { value in
                let predicted = dragStartHeight - Double(value.predictedEndTranslation.height)
                if layout.shouldDismiss(
                    currentHeight: liveDragHeight,
                    startDetent: dragStartDetent,
                    predictedEndHeight: predicted
                ) {
                    Haptics.drawerDetentTick()
                    isEditorFocused = false
                    isDragging = false
                    readerModel.hideReflectionDrawer()
                    return
                }
                let snapped = layout.snappedDetent(
                    currentHeight: liveDragHeight,
                    startDetent: dragStartDetent,
                    predictedEndHeight: predicted
                )
                if snapped != lastTickDetent {
                    Haptics.drawerDetentTick()
                }
                if snapped == .collapsed {
                    isEditorFocused = false
                }
                readerModel.reflectionDrawerDetent = snapped
                isDragging = false
            }
    }

    private static var keyWindowBottomSafeInset: CGFloat {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?
            .safeAreaInsets.bottom ?? 0
    }

    private func updateKeyboardOverlap(
        from notification: Notification,
        containerBottomSafeInset: CGFloat
    ) {
        guard let endFrame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect,
              let screen = UIApplication.shared.connectedScenes
                  .compactMap({ $0 as? UIWindowScene })
                  .first(where: { $0.activationState == .foregroundActive })?.screen else {
            return
        }
        let rawOverlap = max(0, screen.bounds.height - endFrame.origin.y - containerBottomSafeInset)
        let duration = notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double ?? 0.25
        withAnimation(reduceMotion ? nil : .easeOut(duration: duration)) {
            keyboardOverlap = Double(rawOverlap)
        }
    }
}
