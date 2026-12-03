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

    /// Transcription and translation are two separate features, each with
    /// its own hotkey — holding one pastes the raw transcript, holding the
    /// other always translates it. No shared "translation on/off" toggle.
    @Published var transcribeHotkeyOption: HotkeyOption {
        didSet { UserDefaults.standard.set(transcribeHotkeyOption.rawValue, forKey: Keys.transcribeHotkeyOption) }
    }

    @Published var translateHotkeyOption: HotkeyOption {
        didSet { UserDefaults.standard.set(translateHotkeyOption.rawValue, forKey: Keys.translateHotkeyOption) }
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
        static let transcribeHotkeyOption = "transcribeHotkeyOption"
        static let translateHotkeyOption = "translateHotkeyOption"
        static let targetLanguage = "targetLanguage"
        static let hasCompletedOnboarding = "hasCompletedOnboarding"
        static let asrModel = "asrModel"
        static let llmModel = "llmModel"
    }

    private init() {
        let defaults = UserDefaults.standard
        appLanguage = AppLanguage(rawValue: defaults.string(forKey: Keys.appLanguage) ?? "") ?? .english
        gatewayBaseURL = defaults.string(forKey: Keys.gatewayBaseURL) ?? "http://127.0.0.1:8000"
        transcribeHotkeyOption = HotkeyOption(rawValue: defaults.string(forKey: Keys.transcribeHotkeyOption) ?? "") ?? .rightOption
        translateHotkeyOption = HotkeyOption(rawValue: defaults.string(forKey: Keys.translateHotkeyOption) ?? "") ?? .rightCommand
        targetLanguage = defaults.string(forKey: Keys.targetLanguage) ?? "English"
        hasCompletedOnboarding = defaults.bool(forKey: Keys.hasCompletedOnboarding)
        asrModel = defaults.string(forKey: Keys.asrModel) ?? ""
        llmModel = defaults.string(forKey: Keys.llmModel) ?? ""
    }
}
