import SwiftUI

/// Menu-bar-only app (no Dock icon — set `LSUIElement` in Info.plist, see
/// ../README.md). `DictationController` owns the whole push-to-talk
/// dictation loop and starts listening for the global hotkey as soon as
/// it's created.
@main
struct OpenVoiceApp: App {
    @StateObject private var controller = DictationController()

    init() {
        // stdout is fully buffered (not line-buffered) when it's redirected
        // to a file/pipe instead of a terminal, so the debug `print()`
        // calls scattered around this app can sit in memory and vanish if
        // the process is killed rather than exiting cleanly. Disable
        // buffering so every print shows up immediately — useful while
        // this is still being bring-up tested; fine to remove once it
        // isn't needed anymore.
        setvbuf(stdout, nil, _IONBF, 0)
    }

    var body: some Scene {
        MenuBarExtra("OpenVoice", systemImage: controller.statusSymbolName) {
            MenuBarContentView(controller: controller)
        }
        .menuBarExtraStyle(.window)
    }
}
