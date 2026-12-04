import SwiftUI

enum OverlayContent: Equatable {
    case listening
    case transcribing
    case result(text: String, translatedText: String?, speakerLabel: String? = nil)
    case error(String)
}

@MainActor
final class OverlayState: ObservableObject {
    @Published var content: OverlayContent = .listening
}

struct OverlayContentView: View {
    @ObservedObject var state: OverlayState
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        content
            .padding(16)
            .frame(width: 340, height: 100, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.regularMaterial)
            )
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(radius: 12)
    }

    @ViewBuilder
    private var content: some View {
        switch state.content {
        case .listening:
            statusRow(icon: "mic.fill", text: tr("Listening…", "正在录音…"), tint: .accentColor)
        case .transcribing:
            statusRow(icon: "waveform", text: tr("Transcribing…", "正在识别…"), tint: .accentColor)
        case .result(let text, let translatedText, let speakerLabel):
            VStack(alignment: .leading, spacing: 4) {
                if let speakerLabel {
                    Text(speakerLabel)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(text)
                    .font(.body)
                    .lineLimit(2)
                if let translatedText, !translatedText.isEmpty {
                    Text("→ \(translatedText)")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .error(let message):
            statusRow(icon: "exclamationmark.triangle.fill", text: message, tint: .red)
        }
    }

    private func statusRow(icon: String, text: String, tint: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .font(.title2)
            Text(text)
                .font(.body)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
