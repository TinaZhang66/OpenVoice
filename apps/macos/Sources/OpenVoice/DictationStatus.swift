/// The whole state machine the UI cares about. Deliberately small for v1:
/// push-to-talk means there's no separate "recording vs. not" ambiguity —
/// the hotkey being held IS the listening state.
enum DictationStatus: Equatable {
    case idle
    case listening
    case transcribing
    case error(String)

    var isError: Bool {
        if case .error = self { return true }
        return false
    }
}
