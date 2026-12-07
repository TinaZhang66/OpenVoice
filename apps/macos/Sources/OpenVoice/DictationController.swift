import Combine
import Foundation

/// Owns the whole hands-free dictation loop for all three hotkeys: tap the
/// hotkey to start listening, keep talking across as many sentences as you
/// like (the host's own Silero VAD finds each one automatically on a
/// pause, pastes it, and keeps listening for the next), tap the same
/// hotkey again to stop the whole session. This is the one object the UI
/// observes.
@MainActor
final class DictationController: ObservableObject {
    @Published var status: DictationStatus = .idle

    let injector = TextInjector()
    private var transcribeHotkey: HotkeyManager?
    private var translateHotkey: HotkeyManager?
    private var respondHotkey: HotkeyManager?
    /// A second way to stop whichever hands-free session is running,
    /// alongside tapping the same hotkey again — same effect either way
    /// (stopHostListening). Always active, not configurable, since Esc
    /// doing nothing while nothing's listening is harmless.
    private var escapeMonitor: EscapeKeyMonitor?

    /// Which mode's hands-free session is running, across however many
    /// utterances it ends up containing — nil when nothing is listening.
    /// Unlike `status` (which only describes the moment), this stays set
    /// for the whole session, including while a just-finished utterance
    /// is still being transcribed in the background.
    var handsFreeMode: DictationMode?
    private var settingsSubscription: AnyCancellable?

    var listenSession: HostListenSession?
    var pcmStreamer: PCMStreamer?
    var noSpeechTimer: Timer?
    /// True while a just-pasted result is still on screen — so the "done"
    /// event that follows the session's last utterance doesn't cut its
    /// flash short (see handleListenEvent's .final/.done cases).
    var pendingResultFlash = false

    init() {
        rebuildHotkeyManagers()
        escapeMonitor = EscapeKeyMonitor { [weak self] in
            guard let self, let mode = self.handsFreeMode else { return }
            self.stopHostListening(mode: mode)
        }
        // Any hotkey can change any time the Settings window is open;
        // rebuild all three managers so a new key takes effect without an
        // app restart.
        settingsSubscription = Publishers.Merge3(
            AppSettings.shared.$transcribeHotkeyOption.dropFirst().map { _ in () },
            AppSettings.shared.$translateHotkeyOption.dropFirst().map { _ in () },
            AppSettings.shared.$respondHotkeyOption.dropFirst().map { _ in () }
        )
        .sink { [weak self] _ in self?.rebuildHotkeyManagers() }
    }

    private func rebuildHotkeyManagers() {
        print("[OpenVoice] rebuildHotkeyManagers: transcribe=\(AppSettings.shared.transcribeHotkeyOption.rawValue), translate=\(AppSettings.shared.translateHotkeyOption.rawValue), respond=\(AppSettings.shared.respondHotkeyOption.rawValue)")
        transcribeHotkey = HotkeyManager(
            option: AppSettings.shared.transcribeHotkeyOption,
            onTap: { [weak self] in self?.toggleHandsFree(mode: .transcribe) }
        )
        translateHotkey = HotkeyManager(
            option: AppSettings.shared.translateHotkeyOption,
            onTap: { [weak self] in self?.toggleHandsFree(mode: .translate) }
        )
        respondHotkey = HotkeyManager(
            option: AppSettings.shared.respondHotkeyOption,
            onTap: { [weak self] in self?.toggleHandsFree(mode: .respond) }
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

    /// Tap the hotkey to start a hands-free session, tap the same one
    /// again to stop it. A tap on a *different* hotkey while a session is
    /// already running is ignored — only one session at a time.
    private func toggleHandsFree(mode: DictationMode) {
        print("[OpenVoice] \(mode) hotkey tapped, handsFreeMode=\(String(describing: handsFreeMode))")
        if handsFreeMode == mode {
            stopHostListening(mode: mode)
        } else if handsFreeMode == nil {
            startHostListening(mode: mode)
        }
    }

    private func startHostListening(mode: DictationMode) {
        handsFreeMode = mode
        status = .listening
        pendingResultFlash = false
        let targetLanguage = mode == .translate ? AppSettings.shared.targetLanguage : nil
        let session = HostListenSession(mode: mode, targetLanguage: targetLanguage) { [weak self] event in
            Task { @MainActor in self?.handleListenEvent(event, mode: mode) }
        }
        listenSession = session
        let streamer = PCMStreamer()
        do {
            try streamer.start { [weak session] data in
                session?.sendAudio(data)
            }
            pcmStreamer = streamer
            if mode == .respond {
                AgentChatWindowController.shared.sessionDidStart()
            } else {
                OverlayWindowController.shared.show(.listening, mode: mode)
            }
            scheduleNoSpeechTimeout(mode: mode)
        } catch {
            print("[OpenVoice] PCMStreamer.start() failed: \(error)")
            listenSession = nil
            handsFreeMode = nil
            status = .error(error.localizedDescription)
            OverlayWindowController.shared.hide()
        }
    }

    /// Ends the whole session: stop capturing right away, but keep the
    /// WebSocket open until the host confirms (the "done" event) so a
    /// sentence that was still being spoken when the hotkey was tapped
    /// again still gets flushed, transcribed and pasted instead of
    /// discarded.
    private func stopHostListening(mode: DictationMode) {
        handsFreeMode = nil
        noSpeechTimer?.invalidate()
        noSpeechTimer = nil
        pcmStreamer?.stop()
        pcmStreamer = nil
        status = .transcribing
        if mode == .respond {
            AgentChatWindowController.shared.setThinking(true)
        } else {
            OverlayWindowController.shared.show(.transcribing, mode: mode)
        }
        listenSession?.stop()
    }

    /// Give up and end the whole session if nothing is said for this long
    /// — rescheduled after every utterance too, so a long silent gap
    /// between sentences ends the session the same way an initial silence
    /// would.
    func scheduleNoSpeechTimeout(mode: DictationMode) {
        noSpeechTimer?.invalidate()
        noSpeechTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.handsFreeMode == mode, self.listenSession != nil else { return }
                self.stopHostListening(mode: mode)
            }
        }
    }

}
