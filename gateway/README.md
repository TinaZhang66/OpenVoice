# OpenVoice Gateway (v1 simplified demo)

Given time constraints, v1 is a shortcut: instead of the full Swift client +
Rust `openvoice-core` daemon described in `docs/architecture.md` and the
design doc, this is a small standalone Python/FastAPI service that proxies
transcription requests to a local ASR backend. It plays the same role
`openvoice-core`'s provider layer was designed to play, just in Python and
without the IPC/process-supervision machinery — so it's quick to stand up
now, and the Rust/Swift path remains the plan for a later, more polished
version.

The client is a native Swift macOS app (menu bar, hotkey, recording,
Accessibility-based text injection) that talks to this gateway over plain
HTTP — so this gateway has no OS integration code at all and can run on any
machine that can reach the backend, not just the Mac doing the dictating.

## What it does

- `GET /health` — reports whether the gateway itself is up, and which
  backend URL/model it's configured to use (the Swift app's Settings window
  reads this to show the user what backend is active).
- `POST /v1/transcribe` — accepts an audio file (`multipart/form-data`,
  field name `file`), forwards it to the configured backend's
  `/v1/audio/transcriptions` endpoint, and returns `{"text": "..."}`. If the
  request also includes a `target_language` form field (e.g. `"French"`,
  `"Chinese"`), the transcribed text is additionally run through a
  chat-completions translation step and returned as `translated_text`.

## Backend assumption

This gateway does **not** install, start, or manage the ASR backend itself
— that's a deliberate simplification for v1. It assumes something is
already listening at `OPENVOICE_BACKEND_URL` and speaks an OpenAI
Whisper-style transcription API. For the "validate the real local-inference
story" path chosen for this demo, that means:

1. Install and start vllm-metal + vllm-omni on your Mac per
   `../server/local-macos-setup.md`.
2. Confirm it's actually listening on the port you expect, and — since the
   exact request/response shape hasn't been verified against a real server
   yet — check with `curl` that it matches what `app/backend_client.py`
   expects (`multipart/form-data` with `file` + `model` fields in,
   `{"text": "..."}` out). If it doesn't match, that file is the only one
   that needs to change.

If the local backend isn't ready yet, point `OPENVOICE_BACKEND_URL` at any
other OpenAI Whisper-API-compatible endpoint (a cloud API, or a quick
self-hosted one) to unblock testing the gateway and client independently of
vllm-metal's current alpha-quality state — e.g. OpenAI's own transcription
API, which is what `app/backend_client.py`'s request/response shape was
modeled on in the first place:

```bash
export OPENVOICE_BACKEND_URL=https://api.openai.com
export OPENVOICE_BACKEND_MODEL=gpt-4o-mini-transcribe
export OPENVOICE_BACKEND_API_KEY=sk-...   # never commit this; export it in your shell, don't hardcode it
```

This has been confirmed working end-to-end against OpenAI's real transcription
API (recorded audio from the Swift client → this gateway → OpenAI → text
pasted at the cursor).

## Translation

Translation (used when the Swift client's Settings window has a target
language set) is a second, independent step: the transcribed text is sent to
`OPENVOICE_TRANSLATE_URL`'s `/v1/chat/completions` endpoint. It defaults to
the *same* URL/key as transcription, since most setups use one cloud
provider for both — set these only if translation should go to a different
server/model:

```bash
export OPENVOICE_TRANSLATE_URL=https://api.openai.com   # defaults to OPENVOICE_BACKEND_URL
export OPENVOICE_TRANSLATE_MODEL=gpt-4o-mini            # default
export OPENVOICE_TRANSLATE_API_KEY=sk-...               # defaults to OPENVOICE_BACKEND_API_KEY
```

## Running it

```bash
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
OPENVOICE_BACKEND_URL=http://127.0.0.1:8743 \
OPENVOICE_BACKEND_MODEL=Qwen3-ASR-0.6B \
.venv/bin/uvicorn app.main:app --port 8000
```

Environment variables (all optional except the API key, which depends on
the backend):

| Variable | Default | Meaning |
| --- | --- | --- |
| `OPENVOICE_BACKEND_URL` | `http://127.0.0.1:8743` | Base URL of the ASR backend |
| `OPENVOICE_BACKEND_MODEL` | `Qwen3-ASR-0.6B` | Model name sent to the backend |
| `OPENVOICE_BACKEND_TIMEOUT` | `30` | Request timeout in seconds |
| `OPENVOICE_BACKEND_API_KEY` | unset (no auth header sent) | Sent as `Authorization: Bearer <key>` — needed for most cloud APIs, not for a local vllm-metal server |
| `OPENVOICE_TRANSLATE_URL` | same as `OPENVOICE_BACKEND_URL` | Base URL for the translation (chat completions) step |
| `OPENVOICE_TRANSLATE_MODEL` | `gpt-4o-mini` | Model name sent to the translation backend |
| `OPENVOICE_TRANSLATE_API_KEY` | same as `OPENVOICE_BACKEND_API_KEY` | Bearer token for the translation backend |

## Testing

```bash
.venv/bin/pip install pytest pytest-asyncio
.venv/bin/pytest -q
```

All tests run against fakes (in-process fake backends via
`httpx.ASGITransport`, and fake `BackendClient`/`TranslateClient` via
FastAPI dependency overrides) — none of them need a real vllm-metal server,
real OpenAI account, or network access. What they do **not** cover: whether
`app/translate_client.py`'s assumed chat-completions shape matches a real
backend's — it hasn't been run against a real OpenAI chat request yet (only
`backend_client.py`'s transcription shape has been confirmed for real).
