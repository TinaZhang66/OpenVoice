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
/// GatewayClient (gateway URL). Single shared instance rather than
/// dependency-injected everywhere, to keep v1 simple.
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    @Published var appLanguage: AppLanguage {
        didSet { UserDefaults.standard.set(appLanguage.rawValue, forKey: Keys.appLanguage) }
    }

    @Published var gatewayBaseURL: String {
        didSet { UserDefaults.standard.set(gatewayBaseURL, forKey: Keys.gatewayBaseURL) }
    }

    /// When on, DictationController sends audio to the local host
    /// (HostClient) instead of the cloud gateway (GatewayClient) — Phase 1
    /// of adopting PR3's local-model host. Off by default since the host
    /// needs its model servers running (host/workers/start_local.sh), which
    /// the cloud gateway doesn't.
    @Published var useLocalHost: Bool {
        didSet { UserDefaults.standard.set(useLocalHost, forKey: Keys.useLocalHost) }
    }

    @Published var localHostBaseURL: String {
        didSet { UserDefaults.standard.set(localHostBaseURL, forKey: Keys.localHostBaseURL) }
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

    /// Respond mode (spoken Q&A) only exists on the local host — see
    /// DictationMode.respond.
    @Published var respondHotkeyOption: HotkeyOption {
        didSet { UserDefaults.standard.set(respondHotkeyOption.rawValue, forKey: Keys.respondHotkeyOption) }
    }

    /// The language the translate hotkey translates into, e.g. "English",
    /// "Chinese" — sent to the gateway as free text, which forwards it into
    /// an LLM translation prompt. Only used for the translate hotkey; the
    /// transcribe hotkey never translates.
    @Published var targetLanguage: String {
        didSet { UserDefaults.standard.set(targetLanguage, forKey: Keys.targetLanguage) }
    }

    /// Whether the first-run permissions walkthrough has been dismissed —
    /// controls whether it auto-opens on launch. Reopening it later (e.g.
    /// from the menu bar) doesn't touch this flag again.
    @Published var hasCompletedOnboarding: Bool {
        didSet { UserDefaults.standard.set(hasCompletedOnboarding, forKey: Keys.hasCompletedOnboarding) }
    }

    /// Per-request overrides for the ASR/LLM model names, sent to the
    /// gateway on every transcribe call (see GatewayClient.transcribe).
    /// Empty means "use whatever the gateway's own OPENVOICE_BACKEND_MODEL /
    /// _TRANSLATE_MODEL env vars configure" — unlike the backend URL/API
    /// key, a model *name* isn't a secret, so it's fine to pick here.
    @Published var asrModel: String {
        didSet { UserDefaults.standard.set(asrModel, forKey: Keys.asrModel) }
    }

    @Published var llmModel: String {
        didSet { UserDefaults.standard.set(llmModel, forKey: Keys.llmModel) }
    }

    private enum Keys {
        static let appLanguage = "appLanguage"
        static let gatewayBaseURL = "gatewayBaseURL"
        static let useLocalHost = "useLocalHost"
        static let localHostBaseURL = "localHostBaseURL"
        static let enableSpeakerLabels = "enableSpeakerLabels"
        static let transcribeHotkeyOption = "transcribeHotkeyOption"
        static let translateHotkeyOption = "translateHotkeyOption"
        static let respondHotkeyOption = "respondHotkeyOption"
        static let targetLanguage = "targetLanguage"
        static let hasCompletedOnboarding = "hasCompletedOnboarding"
        static let asrModel = "asrModel"
        static let llmModel = "llmModel"
    }

    private init() {
        let defaults = UserDefaults.standard
        appLanguage = AppLanguage(rawValue: defaults.string(forKey: Keys.appLanguage) ?? "") ?? .english
        gatewayBaseURL = defaults.string(forKey: Keys.gatewayBaseURL) ?? "http://127.0.0.1:8000"
        useLocalHost = defaults.bool(forKey: Keys.useLocalHost)
        localHostBaseURL = defaults.string(forKey: Keys.localHostBaseURL) ?? "http://127.0.0.1:8765"
        enableSpeakerLabels = defaults.bool(forKey: Keys.enableSpeakerLabels)
        transcribeHotkeyOption = HotkeyOption(rawValue: defaults.string(forKey: Keys.transcribeHotkeyOption) ?? "") ?? .rightOption
        translateHotkeyOption = HotkeyOption(rawValue: defaults.string(forKey: Keys.translateHotkeyOption) ?? "") ?? .rightCommand
        respondHotkeyOption = HotkeyOption(rawValue: defaults.string(forKey: Keys.respondHotkeyOption) ?? "") ?? .rightControl
        targetLanguage = defaults.string(forKey: Keys.targetLanguage) ?? "English"
        hasCompletedOnboarding = defaults.bool(forKey: Keys.hasCompletedOnboarding)
        asrModel = defaults.string(forKey: Keys.asrModel) ?? ""
        llmModel = defaults.string(forKey: Keys.llmModel) ?? ""
    }
}
