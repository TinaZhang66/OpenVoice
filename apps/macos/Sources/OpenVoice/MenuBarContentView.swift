import SwiftUI

struct MenuBarContentView: View {
    @ObservedObject var controller: DictationController

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(statusLine)
                .font(.headline)

            if !controller.lastTranscript.isEmpty {
                Text(controller.lastTranscript)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }

            Divider()

            Button("Quit OpenVoice") {
                NSApplication.shared.terminate(nil)
            }
        }
        .padding()
        .frame(width: 260)
    }

    private var statusLine: String {
        switch controller.status {
        case .idle:
            return "Hold right ⌥ to dictate"
        case .listening:
            return "Listening…"
        case .transcribing:
            return "Transcribing…"
        case .error(let message):
            return "Error: \(message)"
        }
    }
}
