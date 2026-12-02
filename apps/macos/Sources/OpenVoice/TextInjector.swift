import AppKit
import Carbon.HIToolbox

/// v1's text-injection shortcut: clipboard + simulated Cmd+V, restoring
/// whatever was on the clipboard before. This is the same fallback the
/// design doc describes for when a real Accessibility-based insertion
/// fails — for v1 it's just the primary (and only) path, skipping the
/// AXUIElement focus/verify step for now. Matches what Voxt does for its
/// own paste mechanism, per the architecture research in chat.
///
/// Needs Accessibility permission (System Settings > Privacy & Security >
/// Accessibility) to post synthetic key events system-wide.
final class TextInjector {
    func paste(_ text: String) {
        let pasteboard = NSPasteboard.general
        let previousContents = pasteboard.string(forType: .string)

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        simulateCommandV()

        guard let previousContents else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            pasteboard.clearContents()
            pasteboard.setString(previousContents, forType: .string)
        }
    }

    private func simulateCommandV() {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        let vKeyCode = CGKeyCode(kVK_ANSI_V)

        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: true)
        keyDown?.flags = .maskCommand
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: false)
        keyUp?.flags = .maskCommand

        keyDown?.post(tap: .cghidEventTap)
        keyUp?.post(tap: .cghidEventTap)
    }
}
