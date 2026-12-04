import SwiftUI

struct SettingsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.openWindow) private var openWindow
    @State private var selectedPreset: String = ""
    @State private var healthText: String = ""

    private let languagePresets: [(label: String, value: String)] = LanguagePreset.all + [("Custom…", "__custom__")]

    var body: some View {
        Form {
            Section(tr("Hotkeys", "热键")) {
                Picker(tr("Transcribe", "转写"), selection: $settings.transcribeHotkeyOption) {
                    ForEach(transcribeHotkeyChoices) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                Picker(tr("Translate", "翻译"), selection: $settings.translateHotkeyOption) {
                    ForEach(translateHotkeyChoices) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                Picker(tr("Respond", "问答"), selection: $settings.respondHotkeyOption) {
                    ForEach(respondHotkeyChoices) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                Text(tr("Tap a key to start listening hands-free — no need to hold it. It keeps transcribing sentence by sentence as you pause between them, until you tap the same key again to stop. Transcribe pastes the raw transcript. Translate always translates it (see below) before pasting. Respond answers what you said instead of transcribing it, and pastes the answer — it only works with the local host (below), regardless of the cloud/local toggle. No two of these can be set to the same key.",
                        "按一下即可开始免提聆听，不需要按住。只要你停顿换气，它就会自动把刚说的那句识别并粘贴，然后继续听下一句，直到再按一次同一个键才停止。转写会直接粘贴原文；翻译会先翻译（见下方目标语言）再粘贴；问答会回答你说的内容而不是转写它，并粘贴回答——这个模式只能用本地 Host（见下方），跟云端/本地开关无关。三个热键不能设成同一个键。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section(tr("Translation", "翻译")) {
                Picker(tr("Translate to", "翻译目标语言"), selection: $selectedPreset) {
                    ForEach(languagePresets, id: \.value) { preset in
                        Text(preset.label).tag(preset.value)
                    }
                }
                .onChange(of: selectedPreset) { _, newValue in
                    if newValue != "__custom__" {
                        settings.targetLanguage = newValue
                    }
                }

                if selectedPreset == "__custom__" {
                    TextField(tr("Type a target language, e.g. German", "输入目标语言，例如 German"), text: $settings.targetLanguage)
                        .textFieldStyle(.roundedBorder)
                }

                Text(tr("The language the Translate hotkey above translates into.",
                        "上方「翻译」热键会把语音翻译成这个语言。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section(tr("Backend / Gateway", "后端 / Gateway")) {
                TextField(tr("Gateway URL", "Gateway 地址"), text: $settings.gatewayBaseURL)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    Text(healthText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(tr("Refresh", "刷新")) {
                        Task { await refreshHealth() }
                    }
                }
                Text(tr("The ASR model and API key are configured via environment variables on the gateway process itself (OPENVOICE_BACKEND_MODEL / _API_KEY), not here — so the key never ends up in this app's settings file.",
                        "识别模型和 API key 通过 gateway 进程自身的环境变量配置（OPENVOICE_BACKEND_MODEL / _API_KEY），不在这里设置，所以 key 不会出现在本应用的设置文件里。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section(tr("Local Host (Experimental)", "本地 Host（实验性）")) {
                Toggle(tr("Use local host instead of cloud gateway", "使用本地 Host 代替云端 Gateway"), isOn: $settings.useLocalHost)
                if settings.useLocalHost {
                    TextField(tr("Host URL", "Host 地址"), text: $settings.localHostBaseURL)
                        .textFieldStyle(.roundedBorder)
                }
                Text(tr("Runs ASR/LLM models on this Mac (host/workers/start_local.sh) instead of OpenAI — nothing leaves the device. Vocabulary and model-name overrides above don't apply to this backend yet.",
                        "在本机运行 ASR/LLM 模型（host/workers/start_local.sh），不经过 OpenAI，数据不出设备。上面的词库和模型名覆盖暂不适用于这个后端。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section(tr("Permissions", "权限")) {
                Button(tr("Check system permissions…", "检查系统权限…")) {
                    openWindow(id: "onboarding")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Text(tr("Opens the Microphone / Input Monitoring / Accessibility permission walkthrough.",
                        "打开麦克风 / 输入监控 / 辅助功能权限引导。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section(tr("Language", "语言")) {
                Picker(tr("App language", "界面语言"), selection: $settings.appLanguage) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.displayName).tag(language)
                    }
                }
                Text(tr("Changes every label in this app immediately — not the Mac's system language.",
                        "立即切换本应用所有界面文字，不影响系统语言。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 480, minHeight: 360)
        .onAppear {
            selectedPreset = languagePresets.contains { $0.value == settings.targetLanguage }
                ? settings.targetLanguage
                : "__custom__"
            Task { await refreshHealth() }
        }
    }

    /// Excludes whatever the other two hotkeys are currently set to, so the
    /// user can't bind two features to the same physical key (which would
    /// fire multiple HotkeyManagers for the same press).
    private var transcribeHotkeyChoices: [HotkeyOption] {
        HotkeyOption.allCases.filter { $0 != settings.translateHotkeyOption && $0 != settings.respondHotkeyOption }
    }

    private var translateHotkeyChoices: [HotkeyOption] {
        HotkeyOption.allCases.filter { $0 != settings.transcribeHotkeyOption && $0 != settings.respondHotkeyOption }
    }

    private var respondHotkeyChoices: [HotkeyOption] {
        HotkeyOption.allCases.filter { $0 != settings.transcribeHotkeyOption && $0 != settings.translateHotkeyOption }
    }

    private func refreshHealth() async {
        healthText = tr("Checking…", "检查中…")
        do {
            let info = try await GatewayClient().fetchHealth()
            healthText = tr("Backend: ", "后端：") + info.backendBaseURL + (info.backendModel.map { " · " + tr("Model: ", "模型：") + $0 } ?? "")
        } catch {
            healthText = tr("Couldn't reach gateway: ", "无法连接 gateway：") + error.localizedDescription
        }
    }
}
