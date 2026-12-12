import SwiftUI

struct OfficialRoleCastingView: View {
    let text: String
    let roles: [SpeechRole]
    let onConfirm: ([UUID: String]) throws -> Void
    @State private var proposals: [UUID: String]?
    @State private var selected = Set<UUID>()
    @State private var task: Task<Void, Never>?
    @State private var message: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            if let proposals {
                if proposals.isEmpty { Text("本章暂无合适的音色建议。") }
                ForEach(roles) { role in
                    if let voice = proposals[role.id] {
                        Toggle(isOn: Binding(get: { selected.contains(role.id) }, set: { value in
                            if value { selected.insert(role.id) } else { selected.remove(role.id) }
                        })) {
                            Text(role.name)
                            Text(voice).foregroundStyle(.secondary)
                        }
                    }
                }
                Button("确认所选音色") {
                    do {
                        try onConfirm(proposals.filter { selected.contains($0.key) })
                        dismiss()
                    } catch { message = error.localizedDescription }
                }
                .disabled(selected.isEmpty)
            } else if task != nil {
                ProgressView("正在为角色选音色…")
            } else if roles.contains(where: \.acceptsOfficialVoiceSuggestion) {
                Button("获取本章角色音色建议") { analyze() }
                NavigationLink("角色分析设置") { SpeechRoleAISettingsView() }
            } else {
                Text("本章暂无待分配音色的角色。")
            }
            if let message { Text(message).foregroundStyle(.secondary) }
        }
        .navigationTitle("AI 推荐角色音色")
        .onDisappear { task?.cancel(); task = nil }
    }

    private func analyze() {
        guard OfficialReaderSpeechWebsite.isConfigured() else {
            message = OfficialReaderSpeechWebsite.unavailableInSelfBuiltMessage
            return
        }
        let settings = SpeechRoleAISettings.load()
        guard settings.usesOfficialGateway else {
            message = String(localized: "请在角色分析设置中选择官方模型。")
            return
        }
        message = nil
        task = Task { @MainActor in
            defer { task = nil }
            do {
                let suggestions = try await SpeechRoleAIAnalyzer.recommendVoices(text: text, roles: roles, settings: settings)
                try Task.checkCancellation()
                guard SpeechRoleAISettings.load() == settings else { throw SpeechRoleAIError.consentRequired }
                proposals = suggestions
            } catch { if !Task.isCancelled { message = error.localizedDescription } }
        }
    }
}
