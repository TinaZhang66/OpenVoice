import Combine
import Foundation

/// Transcription, translation and respond are three separate features —
/// same speech input, different hotkey, different handling of the
/// response. Respond only exists on the local host (PR3's /v1/listen
/// respond mode): there's no cloud-gateway equivalent, so it always
/// streams there regardless of AppSettings.useLocalHost.
enum DictationMode: String, Codable {
    case transcribe
    case translate
    case respond
}

/// Owns the whole hands-free dictation loop for both hotkeys: tap the
/// hotkey to start listening, keep talking across as many sentences as you
/// like (VoiceActivityMonitor ends and transcribes each one automatically
/// on a pause, then listening resumes immediately for the next), tap the
/// same hotkey again to stop the whole session. This is the one object the
/// UI observes.
@MainActor
final class DictationController: ObservableObject {
    @Published private(set) var status: DictationStatus = .idle

    private let recorder = AudioRecorder()
    private let gateway = GatewayClient()
    private let hostClient = HostClient()
    private let injector = TextInjector()
    private var transcribeHotkey: HotkeyManager?
    private var translateHotkey: HotkeyManager?
    private var respondHotkey: HotkeyManager?

    /// Which mode's hands-free session is running, across however many
    /// speech segments it ends up containing — nil when nothing is
    /// listening. Unlike `status` (which only describes the moment), this
    /// stays set for the whole session, including while a just-finished
    /// segment is still uploading in the background.
    private var handsFreeMode: DictationMode?
    private var vadMonitor: VoiceActivityMonitor?
    private var settingsSubscription: AnyCancellable?

    // Local-host streaming path (AppSettings.useLocalHost): server-side
    // Silero VAD over a continuous mic stream, instead of the file-based
    // recorder + client-side VoiceActivityMonitor above. Only one of the
    // two paths is ever active per session.
    private var listenSession: HostListenSession?
    private var pcmStreamer: PCMStreamer?
    private var noSpeechTimer: Timer?
    /// True while a just-pasted result is still on screen — so the "done"
    /// event that follows the session's last utterance doesn't cut its
    /// flash short (see handleListenEvent's .final/.done cases).
    private var pendingResultFlash = false

    init() {
        rebuildHotkeyManagers()
        // Either hotkey can change any time the Settings window is open;
        // rebuild both monitors so a new key takes effect without an app
        // restart.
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
    /// again to stop it. A tap on the *other* hotkey while a session is
    /// already running is ignored — only one session at a time.
    private func toggleHandsFree(mode: DictationMode) {
        print("[OpenVoice] \(mode) hotkey tapped, handsFreeMode=\(String(describing: handsFreeMode))")
        if handsFreeMode == mode {
            stopHandsFreeSession(mode: mode)
        } else if handsFreeMode == nil {
            startHandsFreeSession(mode: mode)
        }
    }

    private func startHandsFreeSession(mode: DictationMode) {
        handsFreeMode = mode
        status = .listening
        // Respond mode only exists on the local host (no gateway
        // equivalent) — it streams there regardless of the useLocalHost
        // toggle, which only chooses the backend for transcribe/translate.
        if mode == .respond || AppSettings.shared.useLocalHost {
            startHostListening(mode: mode)
        } else {
            startSegment(mode: mode)
        }
    }

    /// Ends the whole session: stops listening, and if there's any
    /// in-progress segment, transcribes/pastes it one last time (the same
    /// way the old push-to-talk release did) rather than discarding
    /// whatever was said right before the hotkey was tapped again.
    private func stopHandsFreeSession(mode: DictationMode) {
        if listenSession != nil {
            stopHostListening(mode: mode)
            return
        }
        handsFreeMode = nil
        vadMonitor?.stop()
        vadMonitor = nil
        guard let audioURL = recorder.stop() else {
            status = .idle
            OverlayWindowController.shared.hide()
            return
        }
        status = .transcribing
        OverlayWindowController.shared.show(.transcribing)
        Task {
            await transcribeAndInject(audioURL: audioURL, mode: mode, isHandsFreeSegment: false)
        }
    }

    // MARK: - Local-host streaming (server-side VAD)

    private func startHostListening(mode: DictationMode) {
        let targetLanguage = mode == .translate ? AppSettings.shared.targetLanguage : nil
        pendingResultFlash = false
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
            OverlayWindowController.shared.show(.listening)
            scheduleNoSpeechTimeout(mode: mode)
        } catch {
            print("[OpenVoice] PCMStreamer.start() failed: \(error)")
            listenSession = nil
            handsFreeMode = nil
            status = .error(error.localizedDescription)
            OverlayWindowController.shared.hide()
        }
    }

    /// Mirrors stopHandsFreeSession's file-based teardown: stop capturing
    /// right away, but keep the WebSocket open until the host confirms
    /// (the "done" event) so a sentence that was still being spoken when
    /// the hotkey was tapped again still gets flushed, transcribed and
    /// pasted instead of discarded.
    private func stopHostListening(mode: DictationMode) {
        handsFreeMode = nil
        noSpeechTimer?.invalidate()
        noSpeechTimer = nil
        pcmStreamer?.stop()
        pcmStreamer = nil
        status = .transcribing
        OverlayWindowController.shared.show(.transcribing)
        listenSession?.stop()
    }

    private func scheduleNoSpeechTimeout(mode: DictationMode) {
        noSpeechTimer?.invalidate()
        noSpeechTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.handsFreeMode == mode, self.listenSession != nil else { return }
                self.stopHostListening(mode: mode)
            }
        }
    }

    /// Handles every event HostListenSession reports. The host's VAD does
    /// the segmentation that VoiceActivityMonitor does on the cloud path;
    /// `partial` (live in-progress text) isn't surfaced in the UI yet.
    private func handleListenEvent(_ event: HostListenSession.Event, mode: DictationMode) {
        switch event {
        case .ready, .partial:
            break
        case .speechStart:
            noSpeechTimer?.invalidate()
            noSpeechTimer = nil
        case .speechEnd:
            if handsFreeMode == mode {
                scheduleNoSpeechTimeout(mode: mode)
            }
        case .final(_, let text, let translatedText, let speakerLabel):
            let textToPaste = (mode == .translate || mode == .respond) ? (translatedText ?? text) : text
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { break }
            HistoryStore.shared.add(mode: mode, text: text, translatedText: translatedText, speakerLabel: speakerLabel)
            injector.paste(textToPaste)
            let stillListening = handsFreeMode == mode
            let holdSeconds: TimeInterval = stillListening ? 2 : 3
            pendingResultFlash = true
            OverlayWindowController.shared.show(.result(text: text, translatedText: translatedText, speakerLabel: speakerLabel), autoHideAfter: holdSeconds)
            Task {
                try? await Task.sleep(nanoseconds: UInt64(holdSeconds * 1_000_000_000))
                pendingResultFlash = false
                if stillListening, handsFreeMode == mode {
                    OverlayWindowController.shared.show(.listening)
                }
            }
        case .utteranceError(_, let message):
            // Don't tear down the session over one bad utterance — the
            // host keeps listening for the next one regardless.
            print("[OpenVoice] host listen utterance error: \(message)")
        case .connectionError(let message):
            print("[OpenVoice] host listen connection error: \(message)")
            noSpeechTimer?.invalidate()
            noSpeechTimer = nil
            pcmStreamer?.stop()
            pcmStreamer = nil
            listenSession = nil
            handsFreeMode = nil
            status = .error(message)
            OverlayWindowController.shared.hide()
        case .done:
            if !pendingResultFlash {
                OverlayWindowController.shared.hide()
            }
            listenSession = nil
            status = .idle
        }
    }

    private func startSegment(mode: DictationMode) {
        do {
            try recorder.start()
            OverlayWindowController.shared.show(.listening)
            let monitor = VoiceActivityMonitor(
                recorder: recorder,
                onSegmentEnd: { [weak self] in self?.handleSegmentSilence(mode: mode) },
                onNoSpeechTimeout: { [weak self] in self?.handleNoSpeechTimeout(mode: mode) }
            )
            vadMonitor = monitor
            monitor.start()
        } catch {
            print("[OpenVoice] recorder.start() failed: \(error)")
            handsFreeMode = nil
            status = .error(error.localizedDescription)
            OverlayWindowController.shared.hide()
        }
    }

    /// Called by VoiceActivityMonitor once a pause means a sentence is
    /// probably done. Starts the next segment immediately — so no audio
    /// is lost while this one uploads — then transcribes/pastes this one
    /// in the background.
    private func handleSegmentSilence(mode: DictationMode) {
        guard handsFreeMode == mode else { return }
        vadMonitor?.stop()
        vadMonitor = nil
        let audioURL = recorder.stop()
        startSegment(mode: mode)
        guard let audioURL else { return }
        Task {
            await transcribeAndInject(audioURL: audioURL, mode: mode, isHandsFreeSegment: true)
        }
    }

    /// Nothing was said at all after tapping the hotkey — give up and end
    /// the whole session instead of leaving it listening forever.
    private func handleNoSpeechTimeout(mode: DictationMode) {
        guard handsFreeMode == mode else { return }
        vadMonitor?.stop()
        vadMonitor = nil
        _ = recorder.stop()
        handsFreeMode = nil
        status = .idle
        OverlayWindowController.shared.hide()
    }

    /// `isHandsFreeSegment` distinguishes a mid-session segment (recording
    /// for the next one has already started; this call must not touch the
    /// shared `status`/overlay beyond a transient result flash) from the
    /// session's final segment, ended by tapping the hotkey again (this
    /// call owns `status` the same way the old push-to-talk release did).
    private func transcribeAndInject(audioURL: URL, mode: DictationMode, isHandsFreeSegment: Bool) async {
        defer { try? FileManager.default.removeItem(at: audioURL) }

        // Debug aid: keep a copy of the last recording at a fixed path so
        // it can be inspected even after the temp file above gets cleaned
        // up, regardless of whether the upload succeeds. Fine to remove
        // once recording is confirmed to produce valid audio.
        let debugCopyURL = FileManager.default.temporaryDirectory.appendingPathComponent("openvoice-last-recording.wav")
        try? FileManager.default.removeItem(at: debugCopyURL)
        try? FileManager.default.copyItem(at: audioURL, to: debugCopyURL)

        // Only the translate hotkey ever asks the gateway to translate;
        // the transcribe hotkey always gets the raw transcript back.
        let targetLanguage = mode == .translate ? AppSettings.shared.targetLanguage : nil
        let vocabulary = VocabularyStore.shared.promptHint
        let useLocalHost = AppSettings.shared.useLocalHost
        do {
            print("[OpenVoice] POSTing to \(useLocalHost ? "local host" : "gateway") (mode=\(mode), target_language=\(targetLanguage ?? "none"))...")
            let text: String
            let translatedText: String?
            if useLocalHost {
                // PR3's local host — same request shape, no vocabulary/model
                // overrides wired up yet (Phase 1: validate the basic
                // transcribe/translate path only).
                let result = try await hostClient.transcribe(audioFileURL: audioURL, targetLanguage: targetLanguage)
                text = result.text
                translatedText = result.translatedText
            } else {
                let result = try await gateway.transcribe(
                    audioFileURL: audioURL,
                    targetLanguage: targetLanguage,
                    vocabulary: vocabulary,
                    asrModel: AppSettings.shared.asrModel,
                    llmModel: AppSettings.shared.llmModel
                )
                text = result.text
                translatedText = result.translatedText
            }
            print("[OpenVoice] got text: \(text), translated: \(translatedText ?? "-")")
            // An empty transcript (silence, or audio with no detectable
            // speech) must short-circuit here rather than falling through to
            // translation — the translate backend doesn't error on an empty
            // string, it replies with a chatty "please provide text to
            // translate" message, which would otherwise get pasted as if it
            // were a real result.
            let textToPaste = mode == .translate ? (translatedText ?? text) : text
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                HistoryStore.shared.add(mode: mode, text: text, translatedText: translatedText)
                injector.paste(textToPaste)
                OverlayWindowController.shared.show(.result(text: text, translatedText: translatedText), autoHideAfter: isHandsFreeSegment ? 2 : 3)
                if isHandsFreeSegment {
                    // Restore the "Listening…" overlay once the result
                    // flash auto-hides, since recording for the next
                    // segment is already underway in the background.
                    Task {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        if handsFreeMode == mode {
                            OverlayWindowController.shared.show(.listening)
                        }
                    }
                }
            } else if !isHandsFreeSegment {
                OverlayWindowController.shared.hide()
            }
            if !isHandsFreeSegment {
                status = .idle
            }
        } catch {
            print("[OpenVoice] transcribe failed: \(error)")
            if isHandsFreeSegment {
                // Don't tear down the whole session over one bad segment —
                // recording for the next one is already running.
                print("[OpenVoice] hands-free segment failed, continuing to listen")
            } else {
                // The floating popup only ever shows a successful
                // transcribe/translate result — never the error text
                // itself. Errors still flip the menu bar icon to a
                // warning glyph (see statusSymbolName) so something
                // visibly changed, but nothing gets pasted or shown in
                // the HUD.
                status = .error(error.localizedDescription)
                OverlayWindowController.shared.hide()
            }
        }
    }
}
