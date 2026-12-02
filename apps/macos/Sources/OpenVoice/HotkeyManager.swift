import AppKit
import Carbon.HIToolbox

/// Push-to-talk via the right Option key: hold it down, `onPress` fires;
/// let go, `onRelease` fires. No VAD/endpoint-detection needed anywhere in
/// this app because of that — the key release IS the end-of-utterance
/// signal (see the design doc's "do we even need VAD for push-to-talk?"
/// discussion).
///
/// Right Option has no keyDown/keyUp of its own (it's a pure modifier), so
/// this watches `.flagsChanged` globally and tracks the `.option` flag's
/// transitions for that specific key code.
///
/// Needs "Input Monitoring" permission (System Settings > Privacy &
/// Security > Input Monitoring) to receive global `.flagsChanged` events at
/// all — macOS will prompt automatically the first time this runs, but the
/// user has to flip the toggle and may need to relaunch the app afterward.
final class HotkeyManager {
    private let onPress: () -> Void
    private let onRelease: () -> Void
    private var isPressed = false
    private var monitor: Any?

    init(onPress: @escaping () -> Void, onRelease: @escaping () -> Void) {
        self.onPress = onPress
        self.onRelease = onRelease
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handle(event)
        }
    }

    deinit {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    private func handle(_ event: NSEvent) {
        guard event.keyCode == UInt16(kVK_RightOption) else { return }

        let pressed = event.modifierFlags.contains(.option)
        if pressed && !isPressed {
            isPressed = true
            onPress()
        } else if !pressed && isPressed {
            isPressed = false
            onRelease()
        }
    }
}
