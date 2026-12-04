import SwiftUI

struct SettingsView: View {
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.openWindow) private var openWindow
    @State private var selectedPreset: String = ""
    @State private var healthText: String = ""

    private var languagePresets: [(label: String, value: String)] {
        LanguagePreset.all + [(tr("Custom…", "自定义…"), "__custom__")]
    }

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
                    TextField(tr("Type a target language, e.g. Swahili", "输入目标语言，例如 Swahili"), text: $settings.targetLanguage)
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

            Section(tr("Speaker Labels (Experimental)", "说话人分离（实验性）")) {
                SpeakerLabelsSection()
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

/// Opt-in voice enrolment for host/sessions/speakers.py: record ~10s of
/// solo speech, POST it to /v1/speakers, and list/delete what's enrolled.
/// Labels are advisory only — this never gates any action.
private struct SpeakerLabelsSection: View {
    @ObservedObject private var settings = AppSettings.shared
    private let host = HostClient()
    private let recorder = AudioRecorder()

    @State private var enrolledSpeakers: [HostClient.EnrolledSpeaker] = []
    @State private var newName = ""
    @State private var recordingSecondsLeft: Int?
    @State private var statusText = ""

    private let enrollSeconds = 12

    var body: some View {
        Toggle(tr("Label who's speaking (local host only)", "标注说话人（仅本地 Host）"), isOn: $settings.enableSpeakerLabels)
            .onAppear { Task { await refresh() } }

        HStack {
            TextField(tr("Name", "姓名"), text: $newName)
                .textFieldStyle(.roundedBorder)
            Button(recordingSecondsLeft == nil ? tr("Record \(enrollSeconds)s & Enroll", "录 \(enrollSeconds) 秒并注册") : tr("Recording… \(recordingSecondsLeft!)s", "录音中…\(recordingSecondsLeft!)秒")) {
                Task { await enroll() }
            }
            .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || recordingSecondsLeft != nil)
        }

        if !statusText.isEmpty {
            Text(statusText)
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        if enrolledSpeakers.isEmpty {
            Text(tr("No one enrolled yet — unenrolled voices still get an anonymous S1/S2/… label within a session.",
                    "还没有注册任何人——未注册的声音在一次会话内仍会标 S1/S2 等匿名编号。"))
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            ForEach(enrolledSpeakers) { speaker in
                HStack {
                    Text(speaker.name)
                    Spacer()
                    Button(tr("Remove", "删除"), role: .destructive) {
                        Task { await delete(speaker) }
                    }
                }
            }
        }

        Text(tr("Needs the local host running with OPENVOICE_SPEAKER_MODEL set (host/sessions/models/README.md). Only a voiceprint is stored on this Mac — the enrolment audio itself is discarded. Labels are shown in the overlay and history; they're never pasted into dictated text and never authorize anything.",
                "需要本地 Host 已启动并设置了 OPENVOICE_SPEAKER_MODEL（见 host/sessions/models/README.md）。只有声纹会保存在本机，注册用的音频本身会被丢弃。标注只会显示在悬浮窗和历史记录里，不会被粘贴进听写文本，也不用于授权任何操作。"))
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func enroll() async {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        statusText = ""
        do {
            try recorder.start()
            for remaining in stride(from: enrollSeconds, through: 1, by: -1) {
                recordingSecondsLeft = remaining
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            recordingSecondsLeft = nil
            guard let audioURL = recorder.stop() else {
                statusText = tr("Recording failed.", "录音失败。")
                return
            }
            defer { try? FileManager.default.removeItem(at: audioURL) }
            try await host.enrollSpeaker(name: name, audioFileURL: audioURL)
            newName = ""
            statusText = tr("Enrolled \(name).", "已注册 \(name)。")
            await refresh()
        } catch {
            recordingSecondsLeft = nil
            statusText = tr("Enrolment failed: ", "注册失败：") + error.localizedDescription
        }
    }

    private func delete(_ speaker: HostClient.EnrolledSpeaker) async {
        do {
            try await host.deleteEnrolledSpeaker(id: speaker.id)
            await refresh()
        } catch {
            statusText = tr("Couldn't remove \(speaker.name): ", "无法删除 \(speaker.name)：") + error.localizedDescription
        }
    }

    private func refresh() async {
        do {
            enrolledSpeakers = try await host.listEnrolledSpeakers()
        } catch {
            // Host unreachable or speaker labels not enabled server-side —
            // leave the list as-is rather than showing an alarming error
            // for what's an optional, experimental feature.
        }
    }
}
