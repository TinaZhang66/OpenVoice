/// Transcription, translation and agent (the host's "respond" mode) are
/// three separate features — same speech input, different hotkey,
/// different handling of the response. All three stream through the
/// local host's /v1/listen.
enum DictationMode: String, Codable {
    case transcribe
    case translate
    /// The host's and the API's name for this is "respond" (see
    /// HostListenSession/options.mode) — kept as the raw value here since
    /// that's what's on the wire and in persisted UserDefaults keys, but
    /// shown to the user as "Agent" everywhere (see `label` below).
    case respond

    /// Shown in the overlay (OverlayContentView) so it's clear at a glance
    /// which hotkey's session is running.
    var label: String {
        switch self {
        case .transcribe: return tr("Transcribe", "转写")
        case .translate: return tr("Translate", "翻译")
        case .respond: return tr("Agent", "Agent")
        }
    }

    /// Shared with HistoryView's row icons and the menu bar dropdown's
    /// hotkey list, so the same mode always reads the same icon everywhere.
    var iconName: String {
        switch self {
        case .transcribe: return "waveform"
        case .translate: return "character.bubble"
        case .respond: return "sparkles"
        }
    }
}
