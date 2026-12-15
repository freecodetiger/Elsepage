import AchievementCore
import SwiftUI
import UIKit

/// Non-blocking top banner for a freshly unlocked achievement (P1: never interrupt
/// reading). Auto-dismisses after a short beat; tap to dismiss early.
struct AchievementToast: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let achievement: Achievement
    let onDismiss: () -> Void
    @State private var appeared = false

    var body: some View {
        HStack(spacing: 12) {
            exLibrisStamp
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("藏书票 · 新印").font(ElsepageFont.studyMeta).tracking(0.4).foregroundStyle(ElsepageColor.textTertiary)
                Text(achievement.title)
                    .font(ElsepageFont.studyExLibrisTitle)
                    .tracking(0.6)
                    .foregroundStyle(ElsepageColor.textPrimary)
                Text(achievement.blurb).font(.caption).foregroundStyle(ElsepageColor.textSecondary)
            }
            Spacer(minLength: 8)
            Button(action: onDismiss) {
                Image(systemName: "xmark").font(.caption.weight(.semibold)).foregroundStyle(ElsepageColor.textTertiary)
            }
            .buttonStyle(.plain)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .accessibilityLabel("关闭")
        }
        .padding(14)
        .elsepageFloatingGlass(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, ElsepageSpacing.page)
        .contentShape(Rectangle())
        .onTapGesture { onDismiss() }
        .onAppear { appeared = true }
        // A11Y-02: the toast is transient and non-blocking, so VoiceOver users
        // get the unlock as an announcement (P1: reading is never interrupted).
        .onAppear {
            UIAccessibility.post(notification: .announcement, argument: "新得藏书票：\(achievement.title)")
        }
    }

    /// Miniature double-framed Ex Libris stamp.
    private var exLibrisStamp: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .stroke(ElsepageColor.border, lineWidth: ElsepageBorder.hairline)
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .stroke(ElsepageColor.accent.opacity(0.4), lineWidth: ElsepageBorder.hairline)
                .padding(3)
            icon
                .font(.system(size: 16, weight: .light))
                .foregroundStyle(ElsepageColor.accent)
        }
        .frame(width: 34, height: 42)
        .background(ElsepageColor.surface, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
    }

    /// Achievement moment (PRD §10.3): a single bounce on the badge icon;
    /// suppressed entirely under Reduce Motion.
    @ViewBuilder private var icon: some View {
        if reduceMotion {
            Image(systemName: achievement.systemImage)
        } else {
            Image(systemName: achievement.systemImage)
                .symbolEffect(.bounce, options: .nonRepeating, value: appeared)
        }
    }
}

/// Renders the pending unlock as a top banner with a single success haptic.
/// Applied at every container where an unlock can fire (AppShell, reflection sheet, archive).
struct AchievementToastOverlay: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let achievements: AchievementModel?

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if let record = achievements?.pendingUnlock,
               let definition = Achievement.all.first(where: { $0.id == record.id }) {
                AchievementToast(achievement: definition) { achievements?.dismissPending() }
                    .padding(.top, 56)
                    .transition(reduceMotion ? .identity : .move(edge: .top).combined(with: .opacity))
                    .onAppear { present(record) }
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: achievements?.pendingUnlock?.id)
    }

    @MainActor
    private func present(_ record: AchievementRecord) {
        Haptics.exLibrisStamped()
        Task { [weak achievements] in
            try? await Task.sleep(for: .seconds(3))
            await MainActor.run { achievements?.dismissPending() }
        }
    }
}

extension View {
    func achievementToast(_ achievements: AchievementModel?) -> some View {
        modifier(AchievementToastOverlay(achievements: achievements))
    }
}
