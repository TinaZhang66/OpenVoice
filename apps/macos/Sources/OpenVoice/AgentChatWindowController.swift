import AppKit
import SwiftUI

/// A real, persistent window for Agent (the host's "respond" mode)
/// conversations. Unlike OverlayWindowController's transient HUD (used for
/// Transcribe/Translate — one state at a time, auto-hides after a few
/// seconds), this keeps every turn on screen, appending new ones instead
/// of replacing, across as many hands-free Agent sessions as the user
/// starts in this run of the app — it's never cleared automatically, only
/// by the window's own Clear button.
@MainActor
final class AgentChatWindowController: NSObject, NSWindowDelegate {
    static let shared = AgentChatWindowController()

    let state = AgentChatState()
    private var window: NSWindow?

    private override init() {
        super.init()
    }

    func show() {
        let window = window ?? makeWindow()
        self.window = window
        window.orderFrontRegardless()
    }

    /// Call when a hands-free Agent session starts (the hotkey tap that
    /// begins it) — shows the window and starts the "Listening…" row.
    func sessionDidStart() {
        show()
        state.isSessionActive = true
        state.liveQuestion = ""
        state.isThinking = false
    }

    /// Call when the session fully ends (the host's "done" event, or a
    /// connection error) — stops the "Listening…" row. The window itself
    /// stays open with whatever turns it has; only Clear empties those.
    func sessionDidEnd() {
        state.isSessionActive = false
        state.liveQuestion = ""
        state.isThinking = false
    }

    /// Appends a finished exchange and clears whatever draft/thinking
    /// state was tracking it.
    func addTurn(question: String, answer: String, speakerLabel: String?) {
        state.liveQuestion = ""
        state.isThinking = false
        state.turns.append(AgentTurn(question: question, answer: answer, speakerLabel: speakerLabel))
    }

    func setLiveQuestion(_ text: String) {
        state.liveQuestion = text
    }

    func setThinking(_ thinking: Bool) {
        state.isThinking = thinking
    }

    private func clear() {
        state.turns.removeAll()
    }

    private func makeWindow() -> NSWindow {
        let hosting = NSHostingView(rootView: AgentChatView(state: state, onClear: { [weak self] in self?.clear() }))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 560),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "OpenVoice — " + tr("Agent", "Agent")
        window.contentView = hosting
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        if let screen = NSScreen.main {
            let frame = screen.visibleFrame
            window.setFrameOrigin(NSPoint(x: frame.maxX - 460, y: frame.minY + 80))
        }
        return window
    }

    /// The titlebar's close button just hides the window rather than
    /// destroying it — the conversation (state.turns) is kept, so the next
    /// Agent session's `show()` brings the same transcript back.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }
}
