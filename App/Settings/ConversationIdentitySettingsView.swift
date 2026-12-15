import SwiftUI

/// User-facing preferences for the inline authorship shown in conversations.
/// Names are shared with `ReflectionConversationView` through the same
/// `AppStorage` keys, so changes take effect immediately.
struct ConversationIdentitySettingsView: View {
    @AppStorage("profile.userDisplayName") private var userDisplayName = "我"
    @AppStorage("profile.assistantDisplayName") private var assistantDisplayName = "页外"

    var body: some View {
        Form {
            Section {
                TextField("用户名", text: $userDisplayName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("我")
            } footer: {
                Text("显示在落笔正文上方的淡墨署名位置。")
            }
            .listRowBackground(ElsepageColor.surface)

            Section {
                TextField("AI 名称", text: $assistantDisplayName)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("AI")
            } footer: {
                Text("显示在「页外」批注的落款位置。")
            }
            .listRowBackground(ElsepageColor.surface)

            Section("预览") {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(normalized(userDisplayName, fallback: "我"))
                            .font(ElsepageFont.studyMeta)
                            .tracking(0.4)
                            .foregroundStyle(ElsepageColor.textSecondary)
                        Text("这是一次阅读之后留下的想法。")
                            .font(ElsepageFont.studyUserReflection)
                            .lineSpacing(8)
                            .foregroundStyle(ElsepageColor.textPrimary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    VStack(alignment: .leading, spacing: 8) {
                        Text(normalized(assistantDisplayName, fallback: "页外"))
                            .font(ElsepageFont.studyMeta)
                            .tracking(0.4)
                            .foregroundStyle(ElsepageColor.accent)
                        Text("这是页外对这条记录的回应。")
                            .font(ElsepageFont.studyAssistantBody)
                            .lineSpacing(7)
                            .foregroundStyle(ElsepageColor.textPrimary)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(ElsepageColor.surfaceSecondary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(ElsepageColor.accent)
                            .frame(width: 2)
                            .padding(.vertical, 10)
                    }
                }
                .padding(.vertical, 4)
            }
            .listRowBackground(ElsepageColor.surface)

            Section {
                Button("恢复默认") {
                    userDisplayName = "我"
                    assistantDisplayName = "页外"
                }
            }
            .listRowBackground(ElsepageColor.surface)
        }
        .scrollContentBackground(.hidden)
        .studyPaperCanvas()
        .tint(.elsepageInteractive)
        .navigationTitle("对话身份")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func normalized(_ value: String, fallback: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }
}
