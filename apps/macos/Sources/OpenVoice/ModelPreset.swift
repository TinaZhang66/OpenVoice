import Foundation

/// Known model names to offer as quick picks in the Models tab — plain
/// strings, not secrets, so unlike the backend URL/API key these are safe
/// to pick per-request from the client (see GatewayClient.transcribe).
enum ModelPreset {
    static let asrModels = ["whisper-1", "gpt-4o-transcribe", "gpt-4o-mini-transcribe"]
    static let llmModels = ["gpt-4o-mini", "gpt-4o", "gpt-4.1-mini", "gpt-4.1"]
}
