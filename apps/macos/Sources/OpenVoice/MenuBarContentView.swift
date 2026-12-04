import SwiftUI

struct MenuBarContentView: View {
    @ObservedObject var controller: DictationController
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var historyStore = HistoryStore.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("OpenVoice")
                    .font(.subheadline.bold())
                    .foregroundStyle(.secondary)

                Text(statusLine)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(controller.status.isError ? .red : .primary)

                Picker(tr("Translate to", "翻译目标语言"), selection: $settings.targetLanguage) {
                    ForEach(quickLanguagePresets, id: \.value) { preset in
                        Text(preset.label).tag(preset.value)
                    }
                }
                .pickerStyle(.menu)
            }
            .padding([.horizontal, .top])
            .padding(.bottom, 8)

            // The history list can grow arbitrarily long, and this whole
            // view sits inside a fixed-size MenuBarExtra popover — without
            // a ScrollView + capped height here, a long "Recent" list pushes
            // the Settings/Quit buttons below the popover's edge and they
            // get silently clipped instead of just scrolling into view.
            if !historyStore.entries.isEmpty {
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(tr("Recent", "最近记录"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        ForEach(historyStore.entries.prefix(5)) { entry in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.text)
                                    .font(.caption)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let translated = entry.translatedText, !translated.isEmpty {
                                    Text("→ \(translated)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                }
                .frame(maxHeight: 180)
            }

            Divider()

            VStack(alignment: .leading, spacing: 2) {
                Button(tr("Permissions…", "权限…")) {
                    openWindow(id: "onboarding")
                    NSApp.activate(ignoringOtherApps: true)
                }

                Button(tr("Settings…", "设置…")) {
                    openWindow(id: "settings")
                    NSApp.activate(ignoringOtherApps: true)
                }

                Button(tr("Quit OpenVoice", "退出 OpenVoice")) {
                    NSApplication.shared.terminate(nil)
                }
            }
            .padding()
        }
        .frame(width: 320)
    }

    /// LanguagePreset.all plus, if the user set a custom language via the
    /// full Settings window, a trailing entry for it — so the quick picker
    /// always has a matching tag for whatever is currently selected.
    private var quickLanguagePresets: [(label: String, value: String)] {
        var items = LanguagePreset.all
        let current = settings.targetLanguage
        if !items.contains(where: { $0.value == current }) {
            items.append((label: tr("Custom: ", "自定义：") + current, value: current))
        }
        return items
    }

    private var statusLine: String {
        switch controller.status {
        case .idle:
            return tr(
                "\(settings.transcribeHotkeyOption.displayName) Transcribe · \(settings.translateHotkeyOption.displayName) Translate · \(settings.respondHotkeyOption.displayName) Agent",
                "\(settings.transcribeHotkeyOption.displayName) 转写 · \(settings.translateHotkeyOption.displayName) 翻译 · \(settings.respondHotkeyOption.displayName) Agent"
            )
        case .listening:
            return tr("Listening… (tap the hotkey again to stop)", "正在聆听…（再按一次热键可停止）")
        case .transcribing:
            return tr("Transcribing…", "正在识别…")
        case .error(let message):
            return tr("Error: ", "出错：") + message
        }
    }
}
