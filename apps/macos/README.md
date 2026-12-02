# OpenVoice macOS Client

A minimal native Swift/SwiftUI menu-bar app: hold right Option to dictate,
release to transcribe (via `../gateway`) and paste at the cursor.

**This code was written without a Mac available to compile or run it** —
there's no Xcode/macOS SDK in the container it was written in. The APIs
used are standard, well-documented ones, but treat this as a first draft
to build and fix, not something guaranteed to compile as-is. If Xcode
reports an error, paste the exact error back and it'll get fixed quickly —
that's much faster than guessing.

## What's here

Six Swift files under `OpenVoice/`, no Xcode project file (that has to be
created in Xcode itself — see below):

- `OpenVoiceApp.swift` — app entry point, `MenuBarExtra` scene (no Dock icon)
- `DictationStatus.swift` — the small state enum the UI observes
- `HotkeyManager.swift` — global right-Option push-to-talk detection
- `AudioRecorder.swift` — records straight to a 16kHz mono WAV file
- `GatewayClient.swift` — multipart POST to the gateway's `/v1/transcribe`
- `TextInjector.swift` — clipboard + simulated ⌘V paste
- `DictationController.swift` — wires all of the above together
- `MenuBarContentView.swift` — the menu bar dropdown UI

Deliberately not included in v1: the floating caption overlay, Settings
window, and History window the design doc describes — those are the next
things to add once this core loop (hotkey → record → transcribe → paste)
is confirmed working.

## Setting up the Xcode project

1. **Xcode → File → New → Project → macOS → App.** Product Name:
   `OpenVoice`. Interface: SwiftUI. Language: Swift. Leave Core Data and
   Tests unchecked.
2. Set the deployment target to **macOS 15.0** (matches vllm-metal's
   requirement for the backend this will eventually talk to).
3. Delete the template's `ContentView.swift` and the default `@main`
   App file Xcode generated — they're not used.
4. Drag the six files from `OpenVoice/` in this repo into the Xcode
   project navigator (check "Copy items if needed" and make sure the
   `OpenVoice` target is checked).
5. **Signing & Capabilities tab:** if Xcode added an "App Sandbox"
   capability, remove it. Global hotkey monitoring and posting synthetic
   paste events don't work inside the sandbox — this app has to ship
   unsandboxed (same as Chatterfly/Voxt; it's why those aren't on the Mac
   App Store either).
6. **Info tab**, add these two keys (or edit `Info.plist` directly if your
   template uses one):

   | Key | Type | Value |
   | --- | --- | --- |
   | `Application is agent (UIElement)` (`LSUIElement`) | Boolean | `YES` |
   | `Privacy - Microphone Usage Description` (`NSMicrophoneUsageDescription`) | String | `OpenVoice needs the microphone to transcribe what you say.` |

7. **Build and run** (⌘R).

## Permissions

Three separate system permissions, all requested the first time the
relevant code path runs — macOS won't ask for them upfront:

| Permission | Why | Where to check/grant it |
| --- | --- | --- |
| Microphone | `AudioRecorder` | System Settings → Privacy & Security → Microphone |
| Input Monitoring | `HotkeyManager`'s global `.flagsChanged` monitor | System Settings → Privacy & Security → Input Monitoring |
| Accessibility | `TextInjector`'s synthetic ⌘V | System Settings → Privacy & Security → Accessibility |

If the hotkey or paste don't seem to do anything, check these first —
macOS silently drops the relevant event stream instead of erroring when a
permission is missing, so "nothing happens" is the normal symptom.

## Testing it

1. Start the gateway first (from `../../gateway`):
   ```bash
   .venv/bin/uvicorn app.main:app --port 8000
   ```
2. Make sure something is actually listening at
   `OPENVOICE_BACKEND_URL` for the gateway to forward to — see
   `../../gateway/README.md`. Without a real backend, the gateway will
   return a 502 and the app should show that in its menu bar status.
3. Run the app, click into any text field, hold right Option, say
   something, let go. The text should appear where the cursor was.

## Known gaps / next steps

- The gateway URL is hardcoded to `http://127.0.0.1:8000` in
  `GatewayClient.swift` — no Settings UI yet to change it.
- No visual feedback while listening beyond the menu bar icon/text — the
  design doc's floating caption overlay isn't built yet.
- No history of past dictations.
- Only tested against the gateway's fakes, never against a real backend or
  on a real device — see the design doc's roadmap for what's still
  outstanding.
