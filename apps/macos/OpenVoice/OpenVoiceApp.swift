import SwiftUI

/// Menu-bar-only app (no Dock icon — set `LSUIElement` in Info.plist, see
/// ../README.md). `DictationController` owns the whole push-to-talk
/// dictation loop and starts listening for the global hotkey as soon as
/// it's created.
@main
struct OpenVoiceApp: App {
    @StateObject private var controller = DictationController()

    var body: some Scene {
        MenuBarExtra("OpenVoice", systemImage: controller.statusSymbolName) {
            MenuBarContentView(controller: controller)
        }
        .menuBarExtraStyle(.window)
    }
}
