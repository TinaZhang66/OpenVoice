import Foundation

enum GatewayError: Error, LocalizedError {
    case invalidResponse
    case server(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "gateway returned something that wasn't a valid HTTP response"
        case .server(let message):
            return message
        }
    }
}

/// Talks to ../../gateway over plain HTTP — see gateway/app/main.py for the
/// other side of this contract. No provider-switching logic lives here on
/// purpose: the gateway owns that, this client just uploads a WAV file and
/// reads back `{"text": "...", "translated_text": "..."}`.
final class GatewayClient {
    struct TranscribeResult {
        let text: String
        let translatedText: String?
    }

    struct HealthInfo: Decodable {
        let status: String
        let backendBaseURL: String
        let backendModel: String?
        let translateBaseURL: String?
        let translateModel: String?

        private enum CodingKeys: String, CodingKey {
            case status
            case backendBaseURL = "backend_base_url"
            case backendModel = "backend_model"
            case translateBaseURL = "translate_base_url"
            case translateModel = "translate_model"
        }
    }

    /// Falls back to the default if the user has typed something
    /// unparseable into Settings, rather than crashing.
    private var baseURL: URL {
        URL(string: AppSettings.shared.gatewayBaseURL) ?? URL(string: "http://127.0.0.1:8000")!
    }

    func transcribe(
        audioFileURL: URL,
        targetLanguage: String?,
        vocabulary: String? = nil,
        asrModel: String? = nil,
        llmModel: String? = nil
    ) async throws -> TranscribeResult {
        let url = baseURL.appendingPathComponent("v1/transcribe")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"

        let boundary = "OpenVoice-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = try multipartBody(
            audioFileURL: audioFileURL,
            boundary: boundary,
            targetLanguage: targetLanguage,
            vocabulary: vocabulary,
            asrModel: asrModel,
            llmModel: llmModel
        )

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw GatewayError.invalidResponse
        }
        guard httpResponse.statusCode == 200 else {
            let message = String(data: data, encoding: .utf8) ?? "HTTP \(httpResponse.statusCode)"
            throw GatewayError.server(message)
        }

        struct TranscribeResponse: Decodable { let text: String; let translated_text: String? }
        let decoded = try JSONDecoder().decode(TranscribeResponse.self, from: data)
        return TranscribeResult(text: decoded.text, translatedText: decoded.translated_text)
    }

    /// Used by the Settings window to show which backend/model the gateway
    /// is currently configured to use.
    func fetchHealth() async throws -> HealthInfo {
        let url = baseURL.appendingPathComponent("health")
        let (data, response) = try await URLSession.shared.data(from: url)

        guard let httpResponse = response as? HTTPURLResponse, httpResponse.statusCode == 200 else {
            throw GatewayError.invalidResponse
        }
        return try JSONDecoder().decode(HealthInfo.self, from: data)
    }

    private func multipartBody(
        audioFileURL: URL,
        boundary: String,
        targetLanguage: String?,
        vocabulary: String?,
        asrModel: String?,
        llmModel: String?
    ) throws -> Data {
        let audioData = try Data(contentsOf: audioFileURL)
        var body = Data()

        func append(_ string: String) {
            body.append(string.data(using: .utf8)!)
        }

        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"file\"; filename=\"segment.wav\"\r\n")
        append("Content-Type: audio/wav\r\n\r\n")
        body.append(audioData)
        append("\r\n")

        if let targetLanguage, !targetLanguage.isEmpty {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"target_language\"\r\n\r\n")
            append(targetLanguage)
            append("\r\n")
        }

        if let vocabulary, !vocabulary.isEmpty {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"vocabulary\"\r\n\r\n")
            append(vocabulary)
            append("\r\n")
        }

        if let asrModel, !asrModel.isEmpty {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"asr_model\"\r\n\r\n")
            append(asrModel)
            append("\r\n")
        }

        if let llmModel, !llmModel.isEmpty {
            append("--\(boundary)\r\n")
            append("Content-Disposition: form-data; name=\"llm_model\"\r\n\r\n")
            append(llmModel)
            append("\r\n")
        }

        append("--\(boundary)--\r\n")

        return body
    }
}
