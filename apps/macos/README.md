# OpenVoice macOS Client

A minimal native Swift/SwiftUI menu-bar app: hold right Option to dictate,
release to transcribe (via `../gateway`) and paste at the cursor.

**This code was written without a Mac available to compile or run it** —
there's no Xcode/macOS SDK in the container it was written in. The APIs
used are standard, well-documented ones, but treat this as a first draft
to build and fix, not something guaranteed to compile as-is. If
`swift build` reports an error, paste the exact error back and it'll get
fixed quickly — that's much faster than guessing.

No Xcode required — this builds with the Swift Package Manager (just
Xcode Command Line Tools: `xcode-select --install`, which doesn't need an
Apple ID sign-in, unlike downloading full Xcode from the App Store).

## What's here

Eight Swift files under `Sources/OpenVoice/`, plus `Package.swift` and
`scripts/build-app.sh`:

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

## Building and running it

```bash
cd apps/macos
./scripts/build-app.sh          # debug build
open .build/OpenVoice.app
```

`swift build` alone only produces a bare executable — macOS won't show the
Microphone/Input Monitoring/Accessibility permission prompts correctly, or
respect `LSUIElement` (no Dock icon), for anything that isn't a real `.app`
bundle. `build-app.sh` does that wrapping: builds, assembles
`Contents/{MacOS,Resources}` + `Info.plist`, and ad-hoc code-signs it
(required even for local, unsigned runs — macOS won't launch certain
entitled operations on a completely unsigned binary).

No App Sandbox entitlement is ever added by this path (unlike an Xcode
project template, which sometimes adds one by default) — good, because
global hotkey monitoring and posting synthetic paste events don't work
inside the sandbox. This app has to ship unsandboxed either way (same as
Chatterfly/Voxt; it's why those aren't on the Mac App Store either).

**If permissions seem to reset every time you rebuild**: that's ad-hoc
signing's known instability — each rebuild can get treated as a "new app"
by TCC (the permissions system). Fix: create a local "Code Signing"
certificate in Keychain Access (Certificate Assistant → Create a
Certificate → type Code Signing), then build with:

```bash
OPENVOICE_SIGN_IDENTITY="Your Cert Name" ./scripts/build-app.sh
```

A stable signing identity keeps the same grant across rebuilds.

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
