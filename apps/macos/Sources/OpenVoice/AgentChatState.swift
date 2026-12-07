import Combine
import Foundation

/// One question/answer exchange in the Agent chat window.
struct AgentTurn: Identifiable {
    let id = UUID()
    let date = Date()
    let question: String
    let answer: String
    let speakerLabel: String?
}

@MainActor
final class AgentChatState: ObservableObject {
    @Published var turns: [AgentTurn] = []
    /// Live, in-progress text for the question currently being heard —
    /// a draft row shown below the committed turns, cleared once its
    /// answer lands as a real AgentTurn (or the session ends without one).
    @Published var liveQuestion = ""
    /// Whether the host is still working on an answer for what was just
    /// heard — shown as a lightweight "thinking" row under the draft.
    @Published var isThinking = false
    /// True for the whole hands-free Agent session, from the hotkey tap
    /// that starts it to the one that ends it (or a connection error) —
    /// drives the "Listening…" row shown whenever nothing's being said
    /// and no answer is pending, so the window gives *some* sign of life
    /// immediately on the hotkey tap instead of staying on its empty
    /// placeholder until the first partial transcript arrives ~0.6s later.
    @Published var isSessionActive = false
}
