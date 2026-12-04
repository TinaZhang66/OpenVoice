import Foundation

/// The app's own UI language — independent of the Mac's system language,
/// since this isn't using a real Localizable.strings/String Catalog setup.
/// See `tr(_:_:)` in Localization.swift for how views use this.
enum AppLanguage: String, CaseIterable, Identifiable {
    case english
    case chinese

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .english: return "English"
        case .chinese: return "中文"
        }
    }
}

/// User-configurable settings, persisted via UserDefaults and shared by the
/// Settings window, DictationController (hotkey + target language), and
/// HostClient/HostListenSession (host URL). Single shared instance rather
/// than dependency-injected everywhere, to keep v1 simple.
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    @Published var appLanguage: AppLanguage {
        didSet { UserDefaults.standard.set(appLanguage.rawValue, forKey: Keys.appLanguage) }
    }

    /// The local host (host/sessions/app.py) is the only backend now — the
    /// cloud gateway this used to also support was removed once the host
    /// covered the same ground locally.
    @Published var hostBaseURL: String {
        didSet { UserDefaults.standard.set(hostBaseURL, forKey: Keys.hostBaseURL) }
    }

    /// Opt-in speaker labels on the host-listen path (host/sessions/speakers.py)
    /// — off by default even when the host has the model loaded, since it's
    /// a privacy-sensitive feature (voiceprints, even if local-only).
    @Published var enableSpeakerLabels: Bool {
        didSet { UserDefaults.standard.set(enableSpeakerLabels, forKey: Keys.enableSpeakerLabels) }
    }

    /// Transcription and translation are two separate features, each with
    /// its own hotkey — holding one pastes the raw transcript, holding the
    /// other always translates it. No shared "translation on/off" toggle.
    @Published var transcribeHotkeyOption: HotkeyOption {
        didSet { UserDefaults.standard.set(transcribeHotkeyOption.rawValue, forKey: Keys.transcribeHotkeyOption) }
    }

    @Published var translateHotkeyOption: HotkeyOption {
        didSet { UserDefaults.standard.set(translateHotkeyOption.rawValue, forKey: Keys.translateHotkeyOption) }
    }

    /// Agent mode (spoken Q&A; "respond" in DictationMode/the host API,
    /// shown to the user as "Agent" everywhere in the UI) — see
    /// DictationMode.respond.
    @Published var respondHotkeyOption: HotkeyOption {
        didSet { UserDefaults.standard.set(respondHotkeyOption.rawValue, forKey: Keys.respondHotkeyOption) }
    }

    /// The language the translate hotkey translates into, e.g. "English",
    /// "Chinese" — looked up against HostClient's ISO-code map. Only used
    /// for the translate hotkey; the transcribe hotkey never translates.
    @Published var targetLanguage: String {
        didSet { UserDefaults.standard.set(targetLanguage, forKey: Keys.targetLanguage) }
    }

    /// Whether the first-run permissions walkthrough has been dismissed —
    /// controls whether it auto-opens on launch. Reopening it later (e.g.
    /// from the menu bar) doesn't touch this flag again.
    @Published var hasCompletedOnboarding: Bool {
        didSet { UserDefaults.standard.set(hasCompletedOnboarding, forKey: Keys.hasCompletedOnboarding) }
    }

    /// Options.speed (host/sessions/options.py) — the one backend-model
    /// choice the host actually exposes per request: "accurate" (the full
    /// ASR model) or "fast" (a 4-bit speech model), when the host was
    /// started with OPENVOICE_ASR_FAST_URL. Everything else about which
    /// models run (ASR/LLM/MT) is fixed when the host process starts; see
    /// ModelsView for the read-only breakdown of those.
    @Published var speedPreference: String {
        didSet { UserDefaults.standard.set(speedPreference, forKey: Keys.speedPreference) }
    }

    private enum Keys {
        static let appLanguage = "appLanguage"
        static let hostBaseURL = "localHostBaseURL"  // unchanged key name: keeps the setting across this rename
        static let enableSpeakerLabels = "enableSpeakerLabels"
        static let transcribeHotkeyOption = "transcribeHotkeyOption"
        static let translateHotkeyOption = "translateHotkeyOption"
        static let respondHotkeyOption = "respondHotkeyOption"
        static let targetLanguage = "targetLanguage"
        static let hasCompletedOnboarding = "hasCompletedOnboarding"
        static let speedPreference = "speedPreference"
    }

    private init() {
        let defaults = UserDefaults.standard
        appLanguage = AppLanguage(rawValue: defaults.string(forKey: Keys.appLanguage) ?? "") ?? .english
        hostBaseURL = defaults.string(forKey: Keys.hostBaseURL) ?? "http://127.0.0.1:8765"
        enableSpeakerLabels = defaults.bool(forKey: Keys.enableSpeakerLabels)
        transcribeHotkeyOption = HotkeyOption(rawValue: defaults.string(forKey: Keys.transcribeHotkeyOption) ?? "") ?? .rightOption
        translateHotkeyOption = HotkeyOption(rawValue: defaults.string(forKey: Keys.translateHotkeyOption) ?? "") ?? .rightCommand
        respondHotkeyOption = HotkeyOption(rawValue: defaults.string(forKey: Keys.respondHotkeyOption) ?? "") ?? .rightControl
        targetLanguage = defaults.string(forKey: Keys.targetLanguage) ?? "English"
        hasCompletedOnboarding = defaults.bool(forKey: Keys.hasCompletedOnboarding)
        speedPreference = defaults.string(forKey: Keys.speedPreference) ?? "accurate"
    }
}
