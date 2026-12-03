"""OpenVoice Gateway: a minimal FastAPI service that sits between the
native Swift macOS client (hotkey + recording + Accessibility injection,
in ../apps/macos) and whatever ASR backend is configured — a local
vllm-omni (vllm-metal) server by default, or any other OpenAI
Whisper-API-compatible endpoint (self-hosted remote, or a cloud API) via
OPENVOICE_BACKEND_URL / OPENVOICE_BACKEND_API_KEY. If the client sends a
`target_language`, the transcribed text is also run through a chat-
completions-style translation step (OPENVOICE_TRANSLATE_URL / _MODEL /
_API_KEY, defaulting to the same backend/key used for transcription).

Run with: uvicorn app.main:app --port 8000
"""

from typing import Optional

from fastapi import Depends, FastAPI, File, Form, HTTPException, UploadFile

from .backend_client import BackendClient, BackendError
from .config import settings
from .translate_client import TranslateClient, TranslateError

app = FastAPI(title="OpenVoice Gateway")


def get_backend_client() -> BackendClient:
    return BackendClient(
        base_url=settings.backend_base_url,
        model=settings.backend_model,
        timeout=settings.backend_timeout_seconds,
        api_key=settings.backend_api_key,
    )


def get_translate_client() -> TranslateClient:
    return TranslateClient(
        base_url=settings.translate_backend_url,
        model=settings.translate_model,
        timeout=settings.backend_timeout_seconds,
        api_key=settings.translate_api_key,
    )


@app.get("/health")
async def health() -> dict:
    return {
        "status": "ok",
        "backend_base_url": settings.backend_base_url,
        "backend_model": settings.backend_model,
        "translate_base_url": settings.translate_backend_url,
        "translate_model": settings.translate_model,
    }


@app.post("/v1/transcribe")
async def transcribe(
    file: UploadFile = File(...),
    # `Optional[str]`, not `str | None`: FastAPI/Pydantic re-evaluates this
    # annotation on Python <3.10 and `str | None` fails there even with
    # `from __future__ import annotations` elsewhere in this file.
    target_language: Optional[str] = Form(default=None),
    # Comma-separated custom words/names from the client's personal
    # vocabulary (see apps/macos VocabularyStore) — forwarded as the ASR
    # backend's vocabulary-biasing "prompt" hint.
    vocabulary: Optional[str] = Form(default=None),
    # Per-request model overrides from the client's Models tab (see
    # apps/macos ModelStore) — model *names* aren't secrets like API keys
    # are, so unlike the backend URL/key these are fine to pick per-request
    # rather than only via the gateway's own env vars. Empty/missing means
    # "use whatever OPENVOICE_BACKEND_MODEL / _TRANSLATE_MODEL configured."
    asr_model: Optional[str] = Form(default=None),
    llm_model: Optional[str] = Form(default=None),
    backend: BackendClient = Depends(get_backend_client),
    translator: TranslateClient = Depends(get_translate_client),
) -> dict:
    audio_bytes = await file.read()
    if not audio_bytes:
        raise HTTPException(status_code=400, detail="uploaded file was empty")

    try:
        text = await backend.transcribe(
            audio_bytes, filename=file.filename or "segment.wav", prompt=vocabulary, model=asr_model
        )
    except BackendError as exc:
        raise HTTPException(status_code=502, detail=str(exc)) from exc

    translated_text = None
    # An empty/whitespace-only transcript means the backend heard no
    # speech; skip the translate call rather than asking the LLM to
    # translate nothing, which it won't error on — it just replies with a
    # chatty "please provide text to translate" message that would get
    # treated as a real translation.
    if target_language and text.strip():
        try:
            translated_text = await translator.translate(text, target_language, model=llm_model)
        except TranslateError as exc:
            raise HTTPException(status_code=502, detail=str(exc)) from exc

    return {"text": text, "translated_text": translated_text}
