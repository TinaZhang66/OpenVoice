/// Shared target-language choices for both the quick picker in the menu
/// bar dropdown and the full Settings window, so the two stay in sync.
/// No "don't translate" entry — that's now a separate hotkey
/// (AppSettings.transcribeHotkeyOption), not a toggle on this list.
///
/// On the cloud gateway path `value` is just forwarded as free text into
/// an LLM translation prompt, so any name would work there. But the local
/// host path (HostClient.outputLanguageCode) needs one of its fixed ISO
/// codes — this list is exactly that set (see /v1/capabilities'
/// `output_languages`), so every preset here works on both backends.
/// "Custom…" still exists for anything else, cloud-only.
enum LanguagePreset {
    static let all: [(label: String, value: String)] = [
        ("English", "English"),
        ("Chinese (Simplified)", "Chinese (Simplified)"),
        ("Chinese (Traditional)", "Chinese (Traditional)"),
        ("Cantonese", "Cantonese"),
        ("Japanese", "Japanese"),
        ("Korean", "Korean"),
        ("Spanish", "Spanish"),
        ("French", "French"),
        ("German", "German"),
        ("Italian", "Italian"),
        ("Portuguese", "Portuguese"),
        ("Dutch", "Dutch"),
        ("Russian", "Russian"),
        ("Polish", "Polish"),
        ("Czech", "Czech"),
        ("Ukrainian", "Ukrainian"),
        ("Turkish", "Turkish"),
        ("Arabic", "Arabic"),
        ("Hebrew", "Hebrew"),
        ("Persian", "Persian"),
        ("Hindi", "Hindi"),
        ("Bengali", "Bengali"),
        ("Marathi", "Marathi"),
        ("Gujarati", "Gujarati"),
        ("Urdu", "Urdu"),
        ("Tamil", "Tamil"),
        ("Telugu", "Telugu"),
        ("Indonesian", "Indonesian"),
        ("Malay", "Malay"),
        ("Vietnamese", "Vietnamese"),
        ("Thai", "Thai"),
        ("Burmese", "Burmese"),
        ("Khmer", "Khmer"),
        ("Tagalog", "Tagalog"),
    ]
}
