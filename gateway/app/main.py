"""OpenVoice Gateway: a minimal FastAPI service that sits between the
native Swift macOS client (hotkey + recording + Accessibility injection,
in ../apps/macos) and whatever ASR backend is configured — a local
vllm-omni (vllm-metal) server by default, or any other OpenAI
Whisper-API-compatible endpoint (self-hosted remote, or a cloud API) via
OPENVOICE_BACKEND_URL / OPENVOICE_BACKEND_API_KEY.

Run with: uvicorn app.main:app --port 8000
"""

from fastapi import Depends, FastAPI, File, HTTPException, UploadFile

from .backend_client import BackendClient, BackendError
from .config import settings

app = FastAPI(title="OpenVoice Gateway")


def get_backend_client() -> BackendClient:
    return BackendClient(
        base_url=settings.backend_base_url,
        model=settings.backend_model,
        timeout=settings.backend_timeout_seconds,
        api_key=settings.backend_api_key,
    )


@app.get("/health")
async def health() -> dict:
    return {"status": "ok", "backend_base_url": settings.backend_base_url}


@app.post("/v1/transcribe")
async def transcribe(
    file: UploadFile = File(...),
    backend: BackendClient = Depends(get_backend_client),
) -> dict:
    audio_bytes = await file.read()
    if not audio_bytes:
        raise HTTPException(status_code=400, detail="uploaded file was empty")

    try:
        text = await backend.transcribe(audio_bytes, filename=file.filename or "segment.wav")
    except BackendError as exc:
        raise HTTPException(status_code=502, detail=str(exc)) from exc

    return {"text": text}
