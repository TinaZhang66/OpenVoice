"""Tests for TranslateClient, against a fake in-process chat-completions
server (no real network, no real OpenAI/vllm needed) via httpx's ASGI
transport."""

import httpx
import pytest
from fastapi import FastAPI, Header
from starlette.requests import Request
from starlette.responses import JSONResponse
from typing import Optional

from app.translate_client import TranslateClient, TranslateError


def make_fake_backend(reply: str = "", status_code: int = 200) -> FastAPI:
    fake = FastAPI()

    @fake.post("/v1/chat/completions")
    async def fake_chat(request: Request, authorization: Optional[str] = Header(default=None)):
        body = await request.json()
        user_message = body["messages"][-1]["content"]
        text = reply or f"echo: {user_message}"
        return JSONResponse(
            {"choices": [{"message": {"content": text}}]},
            status_code=status_code,
        )

    return fake


def client_against(fake_app: FastAPI, **kwargs) -> TranslateClient:
    transport = httpx.ASGITransport(app=fake_app)
    return TranslateClient(base_url="http://fake-backend", transport=transport, **kwargs)


@pytest.mark.asyncio
async def test_translate_returns_content_from_backend():
    fake = make_fake_backend(reply="Bonjour le monde")
    client = client_against(fake, model="test-model")

    text = await client.translate("Hello world", "French")

    assert text == "Bonjour le monde"


@pytest.mark.asyncio
async def test_translate_sends_the_text_being_translated():
    fake = make_fake_backend()  # fake echoes "echo: <user message>"
    client = client_against(fake, model="test-model")

    text = await client.translate("Hello world", "French")

    assert text == "echo: Hello world"


@pytest.mark.asyncio
async def test_translate_raises_on_http_failure():
    fake = make_fake_backend(reply="irrelevant", status_code=500)
    client = client_against(fake, model="test-model")

    with pytest.raises(TranslateError):
        await client.translate("Hello world", "French")


@pytest.mark.asyncio
async def test_translate_raises_on_unexpected_response_shape():
    fake = FastAPI()

    @fake.post("/v1/chat/completions")
    async def fake_chat():
        return JSONResponse({"unexpected": "shape"})

    client = client_against(fake, model="test-model")

    with pytest.raises(TranslateError, match="unexpected shape"):
        await client.translate("Hello world", "French")
