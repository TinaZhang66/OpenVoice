/// Shared target-language choices for both the quick picker in the menu
/// bar dropdown and the full Settings window, so the two stay in sync.
/// No "don't translate" entry — that's now a separate hotkey
/// (AppSettings.transcribeHotkeyOption), not a toggle on this list.
enum LanguagePreset {
    static let all: [(label: String, value: String)] = [
        ("English", "English"),
        ("Chinese", "Chinese"),
        ("Japanese", "Japanese"),
        ("Korean", "Korean"),
    ]
}
