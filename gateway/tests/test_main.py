"""Tests for the gateway's own HTTP surface, with the real backend client
swapped out for a fake via FastAPI's dependency override (so these don't
touch the network or need a real vllm-metal server either)."""

from __future__ import annotations  # PEP 604 `X | None` needs this on Python < 3.10

from fastapi.testclient import TestClient

from app.backend_client import BackendError
from app.main import app, get_backend_client, get_translate_client
from app.translate_client import TranslateError


class FakeBackendClient:
    def __init__(self, text: str | None = None, error: str | None = None):
        self._text = text
        self._error = error
        self.last_prompt: str | None = None
        self.last_model: str | None = None

    async def transcribe(
        self, audio_bytes: bytes, filename: str = "segment.wav", prompt: str | None = None, model: str | None = None
    ) -> str:
        self.last_prompt = prompt
        self.last_model = model
        if self._error is not None:
            raise BackendError(self._error)
        return self._text or ""


class FakeTranslateClient:
    def __init__(self, text: str | None = None, error: str | None = None):
        self._text = text
        self._error = error
        self.last_model: str | None = None

    async def translate(self, text: str, target_language: str, model: str | None = None) -> str:
        self.last_model = model
        if self._error is not None:
            raise TranslateError(self._error)
        return self._text or f"[{target_language}] {text}"


def override_with(fake: FakeBackendClient, translate_fake: FakeTranslateClient | None = None):
    app.dependency_overrides[get_backend_client] = lambda: fake
    app.dependency_overrides[get_translate_client] = lambda: translate_fake or FakeTranslateClient()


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
    assert response.json() == {"text": "hello from the backend", "translated_text": None}
    app.dependency_overrides.clear()


def test_transcribe_forwards_vocabulary_as_backend_prompt():
    fake_backend = FakeBackendClient(text="hello")
    override_with(fake_backend)
    client = TestClient(app)

    response = client.post(
        "/v1/transcribe",
        files={"file": ("segment.wav", b"fake-wav-bytes", "audio/wav")},
        data={"vocabulary": "Kubernetes, Xi'an"},
    )

    assert response.status_code == 200
    assert fake_backend.last_prompt == "Kubernetes, Xi'an"
    app.dependency_overrides.clear()


def test_transcribe_forwards_model_overrides():
    fake_backend = FakeBackendClient(text="hello")
    fake_translator = FakeTranslateClient()
    override_with(fake_backend, fake_translator)
    client = TestClient(app)

    response = client.post(
        "/v1/transcribe",
        files={"file": ("segment.wav", b"fake-wav-bytes", "audio/wav")},
        data={"target_language": "French", "asr_model": "whisper-1", "llm_model": "gpt-4o"},
    )

    assert response.status_code == 200
    assert fake_backend.last_model == "whisper-1"
    assert fake_translator.last_model == "gpt-4o"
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


def test_transcribe_with_target_language_returns_translated_text():
    override_with(
        FakeBackendClient(text="hello world"),
        FakeTranslateClient(text="Bonjour le monde"),
    )
    client = TestClient(app)

    response = client.post(
        "/v1/transcribe",
        files={"file": ("segment.wav", b"fake-wav-bytes", "audio/wav")},
        data={"target_language": "French"},
    )

    assert response.status_code == 200
    assert response.json() == {"text": "hello world", "translated_text": "Bonjour le monde"}
    app.dependency_overrides.clear()


def test_transcribe_without_target_language_skips_translation():
    override_with(FakeBackendClient(text="hello world"))
    client = TestClient(app)

    response = client.post(
        "/v1/transcribe",
        files={"file": ("segment.wav", b"fake-wav-bytes", "audio/wav")},
    )

    assert response.status_code == 200
    assert response.json() == {"text": "hello world", "translated_text": None}
    app.dependency_overrides.clear()


def test_transcribe_returns_502_when_translation_fails():
    override_with(
        FakeBackendClient(text="hello world"),
        FakeTranslateClient(error="translate backend unreachable"),
    )
    client = TestClient(app)

    response = client.post(
        "/v1/transcribe",
        files={"file": ("segment.wav", b"fake-wav-bytes", "audio/wav")},
        data={"target_language": "French"},
    )

    assert response.status_code == 502
    assert "translate backend unreachable" in response.json()["detail"]
    app.dependency_overrides.clear()
