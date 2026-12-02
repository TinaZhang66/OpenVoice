import Foundation

/// Owns the whole push-to-talk loop: hotkey → record → POST to the gateway
/// → paste. This is the one object the UI observes.
@MainActor
final class DictationController: ObservableObject {
    @Published private(set) var status: DictationStatus = .idle
    @Published private(set) var lastTranscript: String = ""

    private let recorder = AudioRecorder()
    private let gateway = GatewayClient()
    private let injector = TextInjector()
    private var hotkey: HotkeyManager?

    init() {
        hotkey = HotkeyManager(
            onPress: { [weak self] in self?.beginUtterance() },
            onRelease: { [weak self] in self?.endUtterance() }
        )
    }

    var statusSymbolName: String {
        switch status {
        case .idle: return "mic"
        case .listening: return "mic.fill"
        case .transcribing: return "waveform"
        case .error: return "exclamationmark.triangle"
        }
    }

    private func beginUtterance() {
        guard status == .idle else { return }
        status = .listening
        do {
            try recorder.start()
        } catch {
            status = .error("Couldn't start recording: \(error.localizedDescription)")
        }
    }

    private func endUtterance() {
        guard status == .listening else { return }
        guard let audioURL = recorder.stop() else {
            status = .idle
            return
        }

        status = .transcribing
        Task {
            await transcribeAndInject(audioURL: audioURL)
        }
    }

    private func transcribeAndInject(audioURL: URL) async {
        defer { try? FileManager.default.removeItem(at: audioURL) }
        do {
            let text = try await gateway.transcribe(audioFileURL: audioURL)
            if !text.isEmpty {
                lastTranscript = text
                injector.paste(text)
            }
            status = .idle
        } catch {
            status = .error(error.localizedDescription)
        }
    }
}
