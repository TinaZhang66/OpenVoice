import SwiftUI

/// "Models" tab — picks which ASR/LLM model name to send with each
/// request, overriding the gateway's own OPENVOICE_BACKEND_MODEL /
/// _TRANSLATE_MODEL defaults. Deliberately separate from the backend
/// URL/API key in the Settings tab, which stay gateway-side-only since
/// those are secrets — a model name isn't.
struct ModelsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @State private var asrPreset: String = ""
    @State private var llmPreset: String = ""
    @State private var healthText: String = ""

    private static let customValue = "__custom__"

    var body: some View {
        Form {
            Section(tr("Speech recognition (ASR)", "语音识别 (ASR)")) {
                Picker(tr("Model", "模型"), selection: $asrPreset) {
                    ForEach(ModelPreset.asrModels, id: \.self) { model in
                        Text(model).tag(model)
                    }
                    Text(tr("Gateway default", "使用网关默认值")).tag("")
                    Text(tr("Custom…", "自定义…")).tag(Self.customValue)
                }
                .onChange(of: asrPreset) { _, newValue in
                    if newValue != Self.customValue {
                        settings.asrModel = newValue
                    }
                }

                if asrPreset == Self.customValue {
                    TextField(tr("Model name", "模型名称"), text: $settings.asrModel)
                        .textFieldStyle(.roundedBorder)
                }

                Text(tr("Sent with every transcription request. Leave on \"Gateway default\" to use whatever OPENVOICE_BACKEND_MODEL the gateway process is configured with.",
                        "每次转写请求都会带上这个模型名。保持「使用网关默认值」则沿用网关进程的 OPENVOICE_BACKEND_MODEL 配置。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section(tr("Translation (LLM)", "翻译 (LLM)")) {
                Picker(tr("Model", "模型"), selection: $llmPreset) {
                    ForEach(ModelPreset.llmModels, id: \.self) { model in
                        Text(model).tag(model)
                    }
                    Text(tr("Gateway default", "使用网关默认值")).tag("")
                    Text(tr("Custom…", "自定义…")).tag(Self.customValue)
                }
                .onChange(of: llmPreset) { _, newValue in
                    if newValue != Self.customValue {
                        settings.llmModel = newValue
                    }
                }

                if llmPreset == Self.customValue {
                    TextField(tr("Model name", "模型名称"), text: $settings.llmModel)
                        .textFieldStyle(.roundedBorder)
                }

                Text(tr("Used by the Translate hotkey only. Leave on \"Gateway default\" to use whatever OPENVOICE_TRANSLATE_MODEL the gateway process is configured with.",
                        "仅「翻译」热键会用到。保持「使用网关默认值」则沿用网关进程的 OPENVOICE_TRANSLATE_MODEL 配置。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section(tr("Gateway", "网关")) {
                HStack {
                    Text(healthText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(tr("Refresh", "刷新")) {
                        Task { await refreshHealth() }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 480, minHeight: 360)
        .onAppear {
            asrPreset = presetSelection(for: settings.asrModel, in: ModelPreset.asrModels)
            llmPreset = presetSelection(for: settings.llmModel, in: ModelPreset.llmModels)
            Task { await refreshHealth() }
        }
    }

    /// "" (gateway default) and any preset in the list map to themselves;
    /// anything else is a custom value the user typed in previously.
    private func presetSelection(for value: String, in presets: [String]) -> String {
        value.isEmpty || presets.contains(value) ? value : Self.customValue
    }

    private func refreshHealth() async {
        healthText = tr("Checking…", "检查中…")
        do {
            let info = try await GatewayClient().fetchHealth()
            var parts = ["ASR: " + (info.backendModel ?? "?")]
            if let translateModel = info.translateModel {
                parts.append("LLM: " + translateModel)
            }
            healthText = tr("Gateway defaults — ", "网关默认值 — ") + parts.joined(separator: " · ")
        } catch {
            healthText = tr("Couldn't reach gateway: ", "无法连接 gateway：") + error.localizedDescription
        }
    }
}
