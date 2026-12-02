"""Tests for the gateway's own HTTP surface, with the real backend client
swapped out for a fake via FastAPI's dependency override (so these don't
touch the network or need a real vllm-metal server either)."""

from __future__ import annotations  # PEP 604 `X | None` needs this on Python < 3.10

from fastapi.testclient import TestClient

from app.backend_client import BackendError
from app.main import app, get_backend_client


class FakeBackendClient:
    def __init__(self, text: str | None = None, error: str | None = None):
        self._text = text
        self._error = error

    async def transcribe(self, audio_bytes: bytes, filename: str = "segment.wav") -> str:
        if self._error is not None:
            raise BackendError(self._error)
        return self._text or ""


def override_with(fake: FakeBackendClient):
    app.dependency_overrides[get_backend_client] = lambda: fake


def test_health_reports_ok():
    client = TestClient(app)

    response = client.get("/health")

    assert response.status_code == 200
    assert response.json()["status"] == "ok"


def test_transcribe_returns_backend_text():
    override_with(FakeBackendClient(text="hello from the backend"))
    client = TestClient(app)

    response = client.post(
        "/v1/transcribe",
        files={"file": ("segment.wav", b"fake-wav-bytes", "audio/wav")},
    )

    assert response.status_code == 200
    assert response.json() == {"text": "hello from the backend"}
    app.dependency_overrides.clear()


def test_transcribe_returns_502_when_backend_fails():
    override_with(FakeBackendClient(error="local engine not running"))
    client = TestClient(app)

    response = client.post(
        "/v1/transcribe",
        files={"file": ("segment.wav", b"fake-wav-bytes", "audio/wav")},
    )

    assert response.status_code == 502
    assert "local engine not running" in response.json()["detail"]
    app.dependency_overrides.clear()


def test_transcribe_rejects_empty_file():
    client = TestClient(app)

    response = client.post(
        "/v1/transcribe",
        files={"file": ("segment.wav", b"", "audio/wav")},
    )

    assert response.status_code == 400
