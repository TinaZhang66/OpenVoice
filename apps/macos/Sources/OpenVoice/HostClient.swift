import Foundation

enum HostError: Error, LocalizedError {
    case invalidResponse
    case server(String)
    case unsupportedLanguage(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "host returned something that wasn't a valid HTTP response"
        case .server(let message):
            return message
        case .unsupportedLanguage(let language):
            return "the local host doesn't know the language \"\(language)\""
        }
    }
}

/// Talks to ../../host over plain HTTP — the local-model host pulled in
/// from PR3 (host/sessions/app.py), started with
/// host/workers/start_local.sh. Unlike GatewayClient (which proxies to
/// OpenAI), every model behind this one runs on this Mac; nothing leaves
/// the device. Phase 1 wiring: only /v1/dictate (transcribe/translate),
/// non-streaming — respond mode, MCP tools and speaker labels aren't
/// wired up yet.
final class HostClient {
    struct TranscribeResult {
        let text: String
        let translatedText: String?
    }

    /// LanguagePreset's free-text names -> the host's ISO codes (see
    /// capabilities' `output_languages`). Falls back to treating the value
    /// as already being a code (e.g. a user who typed "zh" into the custom
    /// field), since Settings' language field predates this host and still
    /// stores free text by default. Shared with HostListenSession.
    private static let languageCodes: [String: String] = [
        "english": "en",
        "chinese": "zh",
        "japanese": "ja",
        "korean": "ko",
    ]

    static func outputLanguageCode(for displayName: String) -> String {
        languageCodes[displayName.lowercased()] ?? displayName
    }

    private var baseURL: URL {
        URL(string: AppSettings.shared.localHostBaseURL) ?? URL(string: "http://127.0.0.1:8765")!
    }

    func transcribe(audioFileURL: URL, targetLanguage: String?) async throws -> TranscribeResult {
        let url = baseURL.appendingPathComponent("v1/dictate")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"

        let boundary = "OpenVoice-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = try multipartBody(audioFileURL: audioFileURL, boundary: boundary, targetLanguage: targetLanguage)

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw HostError.invalidResponse
        }
        guard httpResponse.statusCode == 200 else {
            let message = String(data: data, encoding: .utf8) ?? "HTTP \(httpResponse.statusCode)"
            throw HostError.server(message)
        }

        // /v1/dictate always returns `text`; in translate mode that's the
        // translation and `raw` is the original transcript, in transcribe
        // mode `text` is the transcript itself. Either way `text` is what
        // gets pasted, so that's all this needs.
        struct DictateResponse: Decodable { let text: String; let raw: String? }
        let decoded = try JSONDecoder().decode(DictateResponse.self, from: data)
        let isTranslate = targetLanguage != nil
        return TranscribeResult(
            text: isTranslate ? (decoded.raw ?? decoded.text) : decoded.text,
            translatedText: isTranslate ? decoded.text : nil
        )
    }

    private func multipartBody(audioFileURL: URL, boundary: String, targetLanguage: String?) throws -> Data {
        let audioData = try Data(contentsOf: audioFileURL)
        var body = Data()

        func append(_ string: String) {
            body.append(string.data(using: .utf8)!)
        }

        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"audio\"; filename=\"segment.wav\"\r\n")
        append("Content-Type: audio/wav\r\n\r\n")
        body.append(audioData)
        append("\r\n")

        var options: [String: Any] = ["language": "auto"]
        if let targetLanguage, !targetLanguage.isEmpty {
            options["mode"] = "translate"
            options["output_language"] = Self.outputLanguageCode(for: targetLanguage)
        } else {
            options["mode"] = "transcribe"
        }
        let optionsJSON = try JSONSerialization.data(withJSONObject: options)
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"options\"\r\n\r\n")
        body.append(optionsJSON)
        append("\r\n")

        append("--\(boundary)--\r\n")
        return body
    }
}
