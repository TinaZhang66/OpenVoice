"""OpenVoice Gateway: a minimal FastAPI service that sits between the
demo client (hotkey + recording + paste, in ../demo-client) and whatever
ASR backend is configured — for v1 that's a local vllm-omni (vllm-metal)
server running on the same Mac.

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
