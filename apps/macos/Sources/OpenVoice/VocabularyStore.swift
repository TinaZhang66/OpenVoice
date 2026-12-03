import Foundation

/// "个人词库" — custom words (names, jargon, abbreviations) that plain ASR
/// tends to mis-hear. Sent to the gateway as a prompt hint on every
/// transcribe call (see GatewayClient.transcribe), the same vocabulary-
/// biasing mechanism OpenAI's own Whisper API exposes.
final class VocabularyStore: ObservableObject {
    static let shared = VocabularyStore()

    @Published var words: [String] {
        didSet { UserDefaults.standard.set(words, forKey: Keys.words) }
    }

    private enum Keys {
        static let words = "OpenVoice.vocabularyWords"
    }

    private init() {
        words = UserDefaults.standard.stringArray(forKey: Keys.words) ?? []
    }

    /// What actually gets sent to the gateway — nil when the list is
    /// empty, so a user who never touches this tab sends the exact same
    /// request as before this feature existed.
    var promptHint: String? {
        words.isEmpty ? nil : words.joined(separator: ", ")
    }

    func add(_ word: String) {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !words.contains(trimmed) else { return }
        words.append(trimmed)
    }

    func remove(at offsets: IndexSet) {
        words.remove(atOffsets: offsets)
    }
}
