import AppKit
import SwiftUI

/// A small always-on-top, click-through HUD that mirrors the dictation
/// loop's state in real time (Listening → Transcribing → result text, with
/// the translation if any) — shown near the bottom of the screen so the
/// user doesn't have to open the menu bar dropdown to see what was heard.
///
/// Pasting at the cursor (TextInjector) happens independently of this —
/// this window is purely visual feedback, and is deliberately
/// `ignoresMouseEvents` + never activated/made key, so it can never steal
/// focus from whatever app the user is dictating into.
@MainActor
final class OverlayWindowController {
    static let shared = OverlayWindowController()

    private let state = OverlayState()
    private var window: NSWindow?
    private var hideTask: Task<Void, Never>?

    private init() {}

    func show(_ content: OverlayContent, mode: DictationMode? = nil, autoHideAfter: TimeInterval? = nil) {
        hideTask?.cancel()
        state.content = content
        if let mode {
            state.mode = mode
        }

        let window = window ?? makeWindow()
        self.window = window
        position(window)
        window.orderFrontRegardless()

        if let autoHideAfter {
            hideTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(autoHideAfter * 1_000_000_000))
                if !Task.isCancelled {
                    self?.hide()
                }
            }
        }
    }

    func hide() {
        hideTask?.cancel()
        window?.orderOut(nil)
        state.mode = nil
    }

    private func makeWindow() -> NSWindow {
        let hosting = NSHostingView(rootView: OverlayContentView(state: state))
        let window = NSWindow(
            contentRect: .zero,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .floating
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        window.contentView = hosting
        return window
    }

    /// Fixed size (see OverlayContentView) rather than measured from the
    /// SwiftUI content's fitting size — simpler and avoids any risk of
    /// reading a stale layout right after the content changes.
    private func position(_ window: NSWindow) {
        guard let screen = NSScreen.main else { return }
        let size = NSSize(width: 340, height: 100)
        window.setContentSize(size)
        let screenFrame = screen.visibleFrame
        let origin = NSPoint(
            x: screenFrame.midX - size.width / 2,
            y: screenFrame.minY + 90
        )
        window.setFrameOrigin(origin)
    }
}
