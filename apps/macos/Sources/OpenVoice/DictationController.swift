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
        print("[OpenVoice] hotkey pressed, status=\(status)")
        // Allow starting fresh from .idle OR .error — a past failure
        // shouldn't permanently block the next attempt. Only an
        // in-progress .listening/.transcribing blocks a new press.
        guard status == .idle || status.isError else { return }
        status = .listening
        do {
            try recorder.start()
            print("[OpenVoice] recording started")
        } catch {
            print("[OpenVoice] recorder.start() failed: \(error)")
            status = .error("Couldn't start recording: \(error.localizedDescription)")
        }
    }

    private func endUtterance() {
        print("[OpenVoice] hotkey released, status=\(status)")
        guard status == .listening else { return }
        guard let audioURL = recorder.stop() else {
            print("[OpenVoice] recorder.stop() returned nil (nothing recorded)")
            status = .idle
            return
        }
        print("[OpenVoice] recorded to \(audioURL.path)")

        status = .transcribing
        Task {
            await transcribeAndInject(audioURL: audioURL)
        }
    }

    private func transcribeAndInject(audioURL: URL) async {
        defer { try? FileManager.default.removeItem(at: audioURL) }
        do {
            print("[OpenVoice] POSTing to gateway...")
            let text = try await gateway.transcribe(audioFileURL: audioURL)
            print("[OpenVoice] got text: \(text)")
            if !text.isEmpty {
                lastTranscript = text
                injector.paste(text)
            }
            status = .idle
        } catch {
            print("[OpenVoice] transcribe failed: \(error)")
            status = .error(error.localizedDescription)
        }
    }
}
