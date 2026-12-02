"""Tests for BackendClient, against a fake in-process ASR server (no real
network, no real vllm-metal needed) via httpx's ASGI transport."""

import httpx
import pytest
from fastapi import FastAPI, Form, Header, UploadFile, File
from starlette.responses import JSONResponse
from typing import Optional

from app.backend_client import BackendClient, BackendError


def make_fake_backend(response_json=None, status_code: int = 200) -> FastAPI:
    fake = FastAPI()

    @fake.post("/v1/audio/transcriptions")
    async def fake_transcribe(
        file: UploadFile = File(...),
        model: str = Form(...),
        authorization: Optional[str] = Header(default=None),
    ):
        if response_json is not None:
            body = response_json
        elif authorization is not None:
            body = {"text": f"auth: {authorization}"}
        else:
            body = {"text": f"heard: {model}"}
        return JSONResponse(body, status_code=status_code)

    return fake


def client_against(fake_app: FastAPI, **kwargs) -> BackendClient:
    transport = httpx.ASGITransport(app=fake_app)
    return BackendClient(base_url="http://fake-backend", transport=transport, **kwargs)


@pytest.mark.asyncio
async def test_transcribe_returns_text_from_backend():
    fake = make_fake_backend(response_json={"text": "hello world"})
    client = client_against(fake, model="test-model")

    text = await client.transcribe(b"fake-wav-bytes")

    assert text == "hello world"


@pytest.mark.asyncio
async def test_transcribe_sends_configured_model_name():
    fake = make_fake_backend(response_json=None)  # fake echoes "heard: <model>"
    client = client_against(fake, model="Qwen3-ASR-0.6B")

    text = await client.transcribe(b"fake-wav-bytes")

    assert text == "heard: Qwen3-ASR-0.6B"


@pytest.mark.asyncio
async def test_transcribe_sends_bearer_token_when_api_key_set():
    fake = make_fake_backend(response_json=None)
    client = client_against(fake, model="test-model", api_key="secret-123")

    text = await client.transcribe(b"fake-wav-bytes")

    assert text == "auth: Bearer secret-123"


@pytest.mark.asyncio
async def test_transcribe_sends_no_auth_header_when_api_key_unset():
    fake = make_fake_backend(response_json=None)
    client = client_against(fake, model="test-model")

    text = await client.transcribe(b"fake-wav-bytes")

    assert text == "heard: test-model"


@pytest.mark.asyncio
async def test_transcribe_raises_backend_error_on_http_failure():
    fake = make_fake_backend(response_json={"error": "boom"}, status_code=500)
    client = client_against(fake, model="test-model")

    with pytest.raises(BackendError):
        await client.transcribe(b"fake-wav-bytes")


@pytest.mark.asyncio
async def test_transcribe_raises_backend_error_when_text_field_missing():
    fake = make_fake_backend(response_json={"unexpected": "shape"})
    client = client_against(fake, model="test-model")

    with pytest.raises(BackendError, match="missing 'text'"):
        await client.transcribe(b"fake-wav-bytes")
