import ContextRouting
import AppInfrastructure
import Foundation
import ModelProviders
import SwiftUI

#if DEBUG
import PulseUI
#endif

// MARK: - 设置主页

/// Settings root: a grouped navigation list. Each row links to a focused
/// sub-page and shows a live status summary so the user can see what's
/// configured before entering. Destructive actions live in their own pages.
struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("voice.saveAudioByDefault") private var saveAudioByDefault = true
    @AppStorage("profile.userDisplayName") private var userDisplayName = "我"
    @AppStorage("profile.assistantDisplayName") private var assistantDisplayName = "页外"
    @Bindable var model: SettingsRootModel

    var body: some View {
        NavigationStack {
            List {
                Section("AI 连接") {
                    NavigationLink {
                        ChatProviderView(model: model.chat) {
                            await model.deleteChatConfiguration()
                        }
                    } label: {
                        statusRow(title: "聊天模型", status: model.chatStatusText, muted: model.chatStatusColorIsMuted, icon: "bubble.left.and.bubble.right")
                    }
                }
                .listRowBackground(ElsepageColor.surface)

                Section {
                    Toggle("默认保存录音", isOn: $saveAudioByDefault)
                    NavigationLink {
                        ConversationIdentitySettingsView()
                    } label: {
                        statusRow(
                            title: "对话身份",
                            status: "\(normalizedIdentity(userDisplayName, fallback: "我")) · \(normalizedIdentity(assistantDisplayName, fallback: "页外"))",
                            muted: true,
                            icon: "person.2"
                        )
                    }
                } header: {
                    Text("反思与表达")
                } footer: {
                    Text("录音仅在你主动开始录音后生效；打开反思页面不会自动开启麦克风。")
                }
                .listRowBackground(ElsepageColor.surface)

                Section("高级") {
                    NavigationLink {
                        AdvancedRetrievalSettingsView(model: model)
                    } label: {
                        statusRow(
                            title: "高级与检索",
                            status: "Embedding · Reranker · 诊断",
                            muted: true,
                            icon: "slider.horizontal.3"
                        )
                    }
                }
                .listRowBackground(ElsepageColor.surface)

                Section("数据与隐私") {
                    NavigationLink {
                        DataSettingsView(model: model.data)
                    } label: {
                        statusRow(title: "数据与导出", status: "备份与本地存储", muted: true, icon: "internaldrive")
                    }
                }
                .listRowBackground(ElsepageColor.surface)
            }
            .scrollContentBackground(.hidden)
            .studyPaperCanvas()
            .tint(.elsepageInteractive)
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .task { await model.loadAll() }
            .onDisappear { model.clearTransientSecrets() }
        }
        .tint(.elsepageInteractive)
    }

    private func normalizedIdentity(_ value: String, fallback: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? fallback : trimmed
    }

    private func statusRow(title: String, status: String, muted: Bool, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.tint)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(status)
                    .font(.caption)
                    .foregroundStyle(muted ? ElsepageColor.textSecondary : ElsepageColor.success)
            }
        }
        // A11Y-02: title + live status read as one stop.
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 聊天模型

struct ChatProviderView: View {
    @Bindable var model: ProviderSettingsModel
    let onDeleteConfiguration: @MainActor () async -> Void
    @State private var showsDeleteConfirmation = false

    private var canSave: Bool {
        !model.modelID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (model.hasSavedKey
                || !model.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        Form {
            Section("Provider") {
                Picker("服务商", selection: Binding(
                    get: { model.selectedPreset },
                    set: { model.selectPreset($0) }
                )) {
                    ForEach(ModelProviderPreset.allCases) { preset in
                        Text(preset.displayName).tag(preset)
                    }
                }
                if model.selectedPreset == .custom {
                    TextField("Base URL", text: $model.baseURL)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                } else {
                    LabeledContent("Base URL", value: model.baseURL)
                        .font(.footnote)
                        .textSelection(.enabled)
                }
                TextField("模型（按服务商填写）", text: $model.modelID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                SecureField(model.hasSavedKey ? "API Key（已保存）" : "API Key", text: $model.apiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .privacySensitive()
            }
            .listRowBackground(ElsepageColor.surface)

            Section {
                Button("保存配置") { Task { _ = await model.save() } }
                    .disabled(!canSave)
                Button("测试连接") { Task { await model.testConnection() } }
                    .disabled(!canSave)
                if model.hasSavedKey {
                    Button("删除所有 AI 配置和 API Key", role: .destructive) { showsDeleteConfirmation = true }
                }
            } footer: {
                Text("预设会自动使用服务商的官方接口地址：Anthropic 使用原生 Messages API，其余为 OpenAI-compatible。API Key 只保存在本机 Keychain。测试连接使用当前填写的服务商、模型与 Key；模型名请按服务商控制台填写。")
            }
            .listRowBackground(ElsepageColor.surface)
            .disabled(model.isWorking)

            if let status = model.statusMessage {
                Section { Label(status, systemImage: "checkmark.circle.fill").foregroundStyle(Color.elsepageSuccess) }
                .listRowBackground(ElsepageColor.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .studyPaperCanvas()
        .tint(.elsepageInteractive)
        .navigationTitle("聊天模型")
        .navigationBarTitleDisplayMode(.inline)
        .alert("操作失败", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) { Button("好") {} } message: { Text(model.errorMessage ?? "") }
        .alert("删除配置和 API Key？", isPresented: $showsDeleteConfirmation) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                Task { await onDeleteConfiguration() }
            }
        } message: {
            Text("将删除聊天、Embedding 与 Reranker 的全部配置和 API Key（仅本机 Keychain）。")
        }
    }
}

// MARK: - Embedding / Reranker 角色页

struct EmbeddingSettingsView: View {
    @Bindable var model: RAGSettingsModel

    var body: some View {
        Form {
            Section {
                Toggle("启用语义检索", isOn: Binding(
                    get: { model.embeddingEnabled },
                    set: { enabled in Task { enabled ? await model.enableEmbedding() : await model.disableEmbedding() } }
                ))
            }
            .listRowBackground(ElsepageColor.surface)

            Section {
                Picker("Embedding 预设", selection: $model.embeddingPresetSelection) {
                    Text("自定义").tag("")
                    ForEach(ProviderSettingsModel.siliconFlowEmbeddingModels, id: \.model) { preset in
                        Text(preset.name).tag(preset.model)
                    }
                }
                TextField("Embedding 模型", text: $model.embeddingModelID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(model.embeddingEnabled)
                TextField("Embedding Base URL", text: $model.embeddingBaseURL)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                    .disabled(model.embeddingEnabled)
                SecureField(model.embeddingHasSavedKey ? "Embedding API Key（已保存）" : "Embedding API Key", text: $model.embeddingApiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .privacySensitive()
                    .disabled(model.embeddingEnabled)
                if model.embeddingEnabled {
                    Label("语义检索已启用（\(model.embeddingModelID)）", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.elsepageSuccess)
                }
                Button("测试 Embedding") { Task { await model.testEmbedding() } }
                if let status = model.embeddingStatusMessage {
                    Label(status, systemImage: "sparkles").foregroundStyle(ElsepageColor.textSecondary)
                }
            } header: {
                Text("Embedding")
            } footer: {
                Text("为每本书建立向量索引（语义召回）。独立 Base URL 与 API Key（与聊天 Provider 无关）；未配置或失败时自动降级为词法检索。")
            }
            .listRowBackground(ElsepageColor.surface)
            .disabled(model.isEmbeddingWorking)
        }
        .scrollContentBackground(.hidden)
        .studyPaperCanvas()
        .tint(.elsepageInteractive)
        .navigationTitle("Embedding")
        .navigationBarTitleDisplayMode(.inline)
        .alert("操作失败", isPresented: errorBinding) {
            Button("好") {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
    }
}

struct RerankerSettingsView: View {
    @Bindable var model: RAGSettingsModel

    var body: some View {
        Form {
            Section {
                Toggle("启用 Reranker", isOn: Binding(
                    get: { model.rerankerEnabled },
                    set: { enabled in Task { enabled ? await model.enableReranker() : await model.disableReranker() } }
                ))
            }
            .listRowBackground(ElsepageColor.surface)

            Section {
                Picker("Reranker 预设", selection: $model.rerankerPresetSelection) {
                    Text("自定义").tag("")
                    ForEach(ProviderSettingsModel.siliconFlowRerankerModels, id: \.model) { preset in
                        Text(preset.name).tag(preset.model)
                    }
                }
                TextField("Reranker 模型", text: $model.rerankerModelID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(model.rerankerEnabled)
                TextField("Reranker Base URL", text: $model.rerankerBaseURL)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    .autocorrectionDisabled()
                    .disabled(model.rerankerEnabled)
                SecureField(model.rerankerHasSavedKey ? "Reranker API Key（已保存）" : "Reranker API Key", text: $model.rerankerApiKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .privacySensitive()
                    .disabled(model.rerankerEnabled)
                if model.rerankerEnabled {
                    Label("Reranker 已启用（\(model.rerankerModelID)）", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.elsepageSuccess)
                }
                Button("测试 Reranker") { Task { await model.testReranker() } }
                if let status = model.rerankerStatusMessage {
                    Label(status, systemImage: "sparkles").foregroundStyle(ElsepageColor.textSecondary)
                }
            } header: {
                Text("Reranker")
            } footer: {
                Text("对召回候选做精排门禁，低相关的不再作为证据发给 Agent。独立 Base URL 与 API Key；未配置或失败时自动使用融合结果。")
            }
            .listRowBackground(ElsepageColor.surface)
            .disabled(model.isRerankerWorking)
        }
        .scrollContentBackground(.hidden)
        .studyPaperCanvas()
        .tint(.elsepageInteractive)
        .navigationTitle("Reranker")
        .navigationBarTitleDisplayMode(.inline)
        .alert("操作失败", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) { Button("好") {} } message: { Text(model.errorMessage ?? "") }
    }
}

// MARK: - 路由诊断

struct DiagnosticsView: View {
    @Bindable var model: DiagnosticsModel

    var body: some View {
        Form {
            if Perf.shared.isEnabled {
                PerfDiagnosticsView()
            }
            if let diagnostics = model.routingDiagnostics {
                let fallbacks = diagnostics.fallbackCounts.sorted { $0.value > $1.value }
                    .map { "\($0.key): \($0.value)" }
                    .joined(separator: "、")
                Section {
                    LabeledContent("总追踪数", value: "\(diagnostics.totalTraces)")
                    LabeledContent("回退次数", value: fallbacks.isEmpty ? "0" : fallbacks)
                    LabeledContent("路由平均", value: Self.durationText(diagnostics.averageRoutingDuration))
                    LabeledContent("检索平均", value: Self.durationText(diagnostics.averageRetrievalDuration))
                    LabeledContent("回应平均", value: Self.durationText(diagnostics.averageReplyDuration))
                } header: {
                    Text("路由诊断")
                } footer: {
                    Text("记录每次 Agent 回应使用的上下文与耗时，仅存本机摘要，不保存原文。")
                }
                .listRowBackground(ElsepageColor.surface)

                Section {
                    ForEach(model.recentTraces, id: \.id) { trace in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(Self.timeText(trace.createdAt))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(ElsepageColor.textSecondary)
                                Spacer()
                                if trace.usedFallback {
                                    Text(Self.fallbackText(trace))
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(Color.elsepageDanger)
                                } else {
                                    Text("正常")
                                        .font(.caption)
                                        .foregroundStyle(ElsepageColor.textSecondary)
                                }
                            }
                            if trace.usedFallback {
                                Text(Self.fallbackDetailText(trace))
                                    .font(.caption)
                                    .foregroundStyle(ElsepageColor.textSecondary)
                            }
                            Text(Self.metricsText(trace))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(ElsepageColor.textTertiary)
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text("最近路由")
                } footer: {
                    Text("回退原因里 invalidStructuredOutput 表示模型返回的计划无法解析，modelFailure 表示模型请求本身失败（细因为具体错误）。")
                }
                .listRowBackground(ElsepageColor.surface)
            } else {
                Section { Text("暂无诊断数据") }
                .listRowBackground(ElsepageColor.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .studyPaperCanvas()
        .tint(.elsepageInteractive)
        .navigationTitle("路由诊断")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.reload() }
    }

    private static func timeText(_ date: Date) -> String {
        ElsepageDateFormat.dateTime(date)
    }

    private static func fallbackText(_ trace: ContextPlanTrace) -> String {
        if let detail = trace.fallbackDetail, !detail.isEmpty {
            return "\(trace.fallbackReason?.rawValue ?? "unknown") · \(detail)"
        }
        return trace.fallbackReason?.rawValue ?? "unknown"
    }

    private static func fallbackDetailText(_ trace: ContextPlanTrace) -> String {
        let detail = trace.fallbackDetail ?? ""
        let reason = trace.fallbackReason?.rawValue ?? "unknown"
        return detail.isEmpty ? reason : "\(reason)：\(detail)"
    }

    private static func metricsText(_ trace: ContextPlanTrace) -> String {
        var parts = [
            "路由\(Self.secondsText(trace.routingDuration))",
            "检索\(Self.secondsText(trace.retrievalDuration))",
            "回应\(Self.secondsText(trace.replyDuration))",
        ]
        if let metrics = trace.pipelineMetrics {
            var evidence: [String] = []
            if let book = metrics.expandedEvidenceCount { evidence.append("书\(book)") }
            if let thought = metrics.reflectionEvidenceCount { evidence.append("思\(thought)") }
            if let memory = metrics.memoryEvidenceCount { evidence.append("记\(memory)") }
            if !evidence.isEmpty { parts.append("证据 " + evidence.joined(separator: "/")) }
        }
        if let routingTokens = trace.routingTokenUsage?.totalTokens {
            parts.append("路由 tokens \(routingTokens)")
        }
        if let replyTokens = trace.replyTokenUsage?.totalTokens {
            parts.append("回应 tokens \(replyTokens)")
        }
        return parts.joined(separator: " · ")
    }

    private static func secondsText(_ duration: Duration) -> String {
        String(format: "%.2fs", secondsValue(duration))
    }

    private static func durationText(_ duration: Duration?) -> String {
        guard let duration else { return "—" }
        return String(format: "%.2f 秒", secondsValue(duration))
    }

    private static func secondsValue(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) + Double(components.attoseconds) / 1_000_000_000_000_000_000
    }
}

// MARK: - 数据与隐私

struct DataSettingsView: View {
    @Bindable var model: DataSettingsModel
    @State private var showsClearAudioConfirmation = false

    var body: some View {
        Form {
            Section {
                Button("导出我的数据") { Task { await model.exportMyData() } }
                if let url = model.exportedDataURL {
                    ShareLink(item: url) {
                        Label("分享导出的 JSON", systemImage: "square.and.arrow.up")
                    }
                }
            } footer: {
                Text("导出包含你的书籍、阅读位置、高亮、笔记、反思、长期记忆、「AI 眼中的我」与已保存录音，不含 Provider 配置或 API Key。")
            }
            .listRowBackground(ElsepageColor.surface)

            Section {
                LabeledContent("已保存录音", value: "\(model.audioStorageSummary.fileCount) 段")
                LabeledContent("占用空间", value: Self.byteText(model.audioStorageSummary.byteSize))
                Button("清理所有录音", role: .destructive) {
                    showsClearAudioConfirmation = true
                }
                .disabled(model.audioStorageSummary.fileCount == 0 || model.isClearingAudio)
            } header: {
                Text("录音")
            } footer: {
                Text("清理录音只删除音频文件，所有 Reflection 文字、会话和记忆都会保留。")
            }
            .listRowBackground(ElsepageColor.surface)

            Section {
                NavigationLink {
                    AdvancedDataCleanupView(model: model)
                } label: {
                    Text("高级数据清理")
                        .foregroundStyle(ElsepageColor.textSecondary)
                }
            } footer: {
                Text("包含不可撤销的批量清除与重置操作。")
            }
            .listRowBackground(ElsepageColor.surface)
        }
        .scrollContentBackground(.hidden)
        .studyPaperCanvas()
        .tint(.elsepageInteractive)
        .task { model.refreshAudioStorage() }
        .navigationTitle("数据与隐私")
        .navigationBarTitleDisplayMode(.inline)
        .alert("操作失败", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) { Button("好") {} } message: { Text(model.errorMessage ?? "") }
        .alert("清理所有录音？", isPresented: $showsClearAudioConfirmation) {
            Button("取消", role: .cancel) {}
            Button("清理录音", role: .destructive) {
                Task { await model.clearAllAudio() }
            }
        } message: {
            Text("原始录音会被永久删除，Reflection 文字与 Agent 会话不受影响。")
        }
    }

    private static func byteText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// Deeply tucked irreversible cleanup sub-page (`设置 → 数据与导出 → 高级数据清理`).
/// Keeps dangerous bulk resets out of primary reading / thinking surfaces and
/// behind explicit two-stage confirmation.
private struct AdvancedDataCleanupView: View {
    @Bindable var model: DataSettingsModel
    @State private var showsClearMemoriesStage = false
    @State private var showsClearMemoriesAlert = false
    @State private var showsDeleteAllBooksAlert = false
    @State private var showsWipeList = false
    @State private var showsWipeConfirmation = false

    var body: some View {
        Form {
            clearMemoriesSection

            Section {
                Button("删除书籍与索引", role: .destructive) {
                    showsDeleteAllBooksAlert = true
                }
                .disabled(model.isDeletingAllBooks)
            } footer: {
                Text("删除书籍会一并移除数据库记录、音频文件与沙盒文件（含索引），且不可撤销；Provider 配置和 Keychain 不受影响。")
            }
            .listRowBackground(ElsepageColor.surface)

            wipeSection
        }
        .scrollContentBackground(.hidden)
        .studyPaperCanvas()
        .tint(.elsepageInteractive)
        .navigationTitle("高级数据清理")
        .navigationBarTitleDisplayMode(.inline)
        .alert("操作失败", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) { Button("好") {} } message: { Text(model.errorMessage ?? "") }
        .alert("清除全部记忆？", isPresented: $showsClearMemoriesAlert) {
            Button("取消", role: .cancel) {}
            Button("确认清除", role: .destructive) {
                Task {
                    await model.clearAllMemories()
                    showsClearMemoriesStage = false
                }
            }
        } message: {
            Text("AI 记住的每一条长期记忆都会被永久删除且无法撤销。你的书籍、阅读记录、想法与问题不受影响。")
        }
        .alert("删除全部书籍与索引？", isPresented: $showsDeleteAllBooksAlert) {
            Button("取消", role: .cancel) {}
            Button("全部删除", role: .destructive) {
                Task { await model.deleteAllBooks() }
            }
        } message: {
            Text("将删除书库中全部书籍的数据库记录与沙盒文件（含阅读位置、高亮、笔记、反思、会话与索引）。此操作不可撤销。Provider 配置和 API Key 不受影响。")
        }
        .alert("清除所有本地数据？", isPresented: $showsWipeConfirmation) {
            Button("取消", role: .cancel) {}
            Button("清除所有数据", role: .destructive) {
                Task { await model.wipeAllLocalData() }
            }
        } message: {
            Text("以上列出的全部内容将被永久删除，应用会回到首次启动状态。此操作不可撤销。")
        }
    }

    @ViewBuilder private var clearMemoriesSection: some View {
        Section {
            if !showsClearMemoriesStage {
                Button("清除全部记忆", role: .destructive) {
                    showsClearMemoriesStage = true
                }
                .disabled(model.isClearingMemories)
            } else {
                Text("此操作会永久删除所有已形成和待确认的长期记忆，不会删除书籍、阅读记录、想法与问题。")
                    .font(.footnote)
                    .foregroundStyle(ElsepageColor.textSecondary)
                    .padding(.vertical, 2)
                Button("确认清除全部记忆", role: .destructive) {
                    showsClearMemoriesAlert = true
                }
                .disabled(model.isClearingMemories)
            }
        } header: {
            Text("记忆")
        } footer: {
            Text("清除后无法恢复；后续阅读仍可重新沉淀记忆。")
        }
        .listRowBackground(ElsepageColor.surface)
    }

    /// Stage one of the destructive confirmation: the first tap only reveals
    /// what exactly will be deleted; the red confirm button inside opens the
    /// final system alert that performs the wipe.
    @ViewBuilder private var wipeSection: some View {
        Section {
            if !showsWipeList {
                Button("清除所有本地数据", role: .destructive) {
                    showsWipeList = true
                }
                .disabled(model.isWipingAllData)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("将删除以下全部内容：")
                        .font(.subheadline.weight(.semibold))
                    ForEach(Self.wipeScope, id: \.self) { item in
                        Label(item, systemImage: "minus")
                            .font(.footnote)
                            .foregroundStyle(ElsepageColor.textSecondary)
                    }
                }
                .padding(.vertical, 2)
                Button("确认清除所有数据", role: .destructive) {
                    showsWipeConfirmation = true
                }
                .disabled(model.isWipingAllData)
            }
        } footer: {
            Text("清除后应用回到首次启动状态：需要重新配置 Provider 并重新导入书籍。此操作不可撤销。")
        }
        .listRowBackground(ElsepageColor.surface)
    }

    private static let wipeScope = [
        "全部书籍与其 EPUB 文件",
        "全文与向量索引",
        "阅读位置、高亮与笔记",
        "阅读会话与阅读记录（含想法、问题、引用与依据）",
        "选择保存的原始录音文件",
        "长期记忆与成就",
        "Provider 配置与 API Key（Keychain）",
        "全部本地偏好设置",
    ]
}

// MARK: - 高级与检索（二级收拢）

private struct AdvancedRetrievalSettingsView: View {
    @Bindable var model: SettingsRootModel

    var body: some View {
        List {
            Section("语义检索与精排") {
                NavigationLink {
                    EmbeddingSettingsView(model: model.rag)
                } label: {
                    row(title: "Embedding", status: model.embeddingStatusText, muted: model.embeddingStatusColorIsMuted, icon: "square.grid.2x2")
                }
                NavigationLink {
                    RerankerSettingsView(model: model.rag)
                } label: {
                    row(title: "Reranker", status: model.rerankerStatusText, muted: model.rerankerStatusColorIsMuted, icon: "arrow.up.and.down")
                }
            }
            .listRowBackground(ElsepageColor.surface)

            if let ragManagement = model.ragManagement {
                Section("索引管理") {
                    NavigationLink {
                        RAGManagementView(model: ragManagement)
                    } label: {
                        row(title: "每本书的检索进度", status: "索引状态与重新嵌入", muted: true, icon: "doc.text.magnifyingglass")
                    }
                }
                .listRowBackground(ElsepageColor.surface)
            }

            Section("诊断") {
                NavigationLink {
                    DiagnosticsView(model: model.diagnostics)
                } label: {
                    row(title: "路由诊断", status: model.diagnosticsSummary, muted: true, icon: "chart.bar")
                }
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("-pulse") {
                    NavigationLink("网络请求（Pulse）") { ConsoleView() }
                }
                #endif
            }
            .listRowBackground(ElsepageColor.surface)
        }
        .scrollContentBackground(.hidden)
        .studyPaperCanvas()
        .tint(.elsepageInteractive)
        .navigationTitle("高级与检索")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(title: String, status: String, muted: Bool, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.tint)
                .frame(width: 24)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(status)
                    .font(.caption)
                    .foregroundStyle(muted ? ElsepageColor.textSecondary : ElsepageColor.success)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
