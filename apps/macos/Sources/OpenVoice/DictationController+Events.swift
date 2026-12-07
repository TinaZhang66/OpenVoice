import Foundation

extension DictationController {
    /// Handles every event HostListenSession reports.
    func handleListenEvent(_ event: HostListenSession.Event, mode: DictationMode) {
        switch event {
        case .ready:
            break
        case .partial(_, let text):
            // Live in-progress text. The host always streams the raw heard
            // speech here, never a partial translation/answer (see
            // OverlayContent.liveText), so translate mode shows the source
            // language live and only swaps to the translation once
            // `.final` lands; for Agent it's the question being asked,
            // shown as a draft row in AgentChatWindowController.
            guard handsFreeMode == mode else { break }
            if mode == .respond {
                AgentChatWindowController.shared.setLiveQuestion(text)
            } else {
                OverlayWindowController.shared.show(text.isEmpty ? .listening : .liveText(text), mode: mode)
            }
        case .speechStart:
            noSpeechTimer?.invalidate()
            noSpeechTimer = nil
        case .speechEnd:
            if handsFreeMode == mode {
                scheduleNoSpeechTimeout(mode: mode)
                if mode == .respond {
                    // The pause that ends an utterance is also the moment
                    // the host starts working on its answer — show that
                    // immediately rather than waiting for stopHostListening
                    // (which only fires when the whole session ends, not
                    // between utterances within one).
                    AgentChatWindowController.shared.setThinking(true)
                }
            }
        case .final(_, let text, let translatedText, let speakerLabel):
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { break }
            HistoryStore.shared.add(mode: mode, text: text, translatedText: translatedText, speakerLabel: speakerLabel)
            if mode == .respond {
                // Shown in the persistent Agent chat window instead of
                // pasted at the cursor — see AgentChatWindowController.
                // An answer landing uninvited in whatever text field has
                // focus is surprising in a way a transcript/translation
                // isn't, so Agent is read-only at the cursor.
                AgentChatWindowController.shared.addTurn(question: text, answer: translatedText ?? text, speakerLabel: speakerLabel)
                break
            }
            injector.paste(mode == .translate ? (translatedText ?? text) : text)
            let stillListening = handsFreeMode == mode
            let holdSeconds: TimeInterval = stillListening ? 2 : 3
            pendingResultFlash = true
            OverlayWindowController.shared.show(.result(text: text, translatedText: translatedText, speakerLabel: speakerLabel), mode: mode, autoHideAfter: holdSeconds)
            Task {
                try? await Task.sleep(nanoseconds: UInt64(holdSeconds * 1_000_000_000))
                pendingResultFlash = false
                if stillListening, handsFreeMode == mode {
                    OverlayWindowController.shared.show(.listening, mode: mode)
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
            if mode == .respond {
                // The chat window itself stays open (it's persistent, not
                // transient) — just stop the "Listening…"/"Thinking…" rows.
                AgentChatWindowController.shared.sessionDidEnd()
            } else {
                OverlayWindowController.shared.hide()
            }
        case .done:
            if mode == .respond {
                AgentChatWindowController.shared.sessionDidEnd()
            } else if !pendingResultFlash {
                OverlayWindowController.shared.hide()
            }
            listenSession = nil
            status = .idle
        }
    }
}
