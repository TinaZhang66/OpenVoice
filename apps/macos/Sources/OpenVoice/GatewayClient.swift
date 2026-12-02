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
/// reads back `{"text": "..."}`.
final class GatewayClient {
    /// Matches the gateway's default `uvicorn app.main:app --port 8000`.
    /// Not yet exposed in a Settings UI — v1 is hardcoded, per the "keep it
    /// simple" scope. See docs/architecture.md for the planned Settings tab.
    var baseURL = URL(string: "http://127.0.0.1:8000")!

    func transcribe(audioFileURL: URL) async throws -> String {
        let url = baseURL.appendingPathComponent("v1/transcribe")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"

        let boundary = "OpenVoice-\(UUID().uuidString)"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = try multipartBody(audioFileURL: audioFileURL, boundary: boundary)

        let (data, response) = try await URLSession.shared.data(for: request)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw GatewayError.invalidResponse
        }
        guard httpResponse.statusCode == 200 else {
            let message = String(data: data, encoding: .utf8) ?? "HTTP \(httpResponse.statusCode)"
            throw GatewayError.server(message)
        }

        struct TranscribeResponse: Decodable { let text: String }
        let decoded = try JSONDecoder().decode(TranscribeResponse.self, from: data)
        return decoded.text
    }

    private func multipartBody(audioFileURL: URL, boundary: String) throws -> Data {
        let audioData = try Data(contentsOf: audioFileURL)
        var body = Data()

        func append(_ string: String) {
            body.append(string.data(using: .utf8)!)
        }

        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"file\"; filename=\"segment.wav\"\r\n")
        append("Content-Type: audio/wav\r\n\r\n")
        body.append(audioData)
        append("\r\n--\(boundary)--\r\n")

        return body
    }
}
