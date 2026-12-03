"""HTTP client for the local vllm-omni (vllm-metal) ASR backend.

Assumes an OpenAI Whisper-style endpoint (`POST /v1/audio/transcriptions`,
multipart `file` + `model`, JSON response `{"text": "..."}`) because that's
the most common convention for this kind of API and vllm-metal's exact
wire format hasn't been confirmed against a real running server yet (see
docs/architecture.md, "Phase 0"). If it turns out to differ once tested on
a real Mac, only this file should need to change.
"""

from __future__ import annotations  # PEP 604 `X | None` needs this on Python < 3.10

import httpx


class BackendError(Exception):
    """Raised when the backend ASR server can't be reached or returns
    something we don't understand."""


class BackendClient:
    def __init__(
        self,
        base_url: str,
        model: str,
        timeout: float = 30.0,
        api_key: str | None = None,
        transport: httpx.AsyncBaseTransport | None = None,
    ):
        """`transport` is exposed purely so tests can inject
        `httpx.ASGITransport` to hit an in-process fake backend instead of a
        real socket; production code should leave it as None (real network)."""
        self.base_url = base_url.rstrip("/")
        self.model = model
        self.timeout = timeout
        self.api_key = api_key
        self._transport = transport

    async def transcribe(
        self,
        audio_bytes: bytes,
        filename: str = "segment.wav",
        prompt: str | None = None,
        model: str | None = None,
    ) -> str:
        url = f"{self.base_url}/v1/audio/transcriptions"
        files = {"file": (filename, audio_bytes, "audio/wav")}
        # `model` lets a request override the gateway's configured default
        # (see apps/macos ModelStore / Models tab) without needing a new
        # client instance per request.
        data = {"model": model or self.model}
        if prompt:
            # OpenAI's Whisper-style "prompt" param biases transcription
            # toward specific spellings/vocabulary — not a chat prompt, just
            # a hint string of words likely to appear.
            data["prompt"] = prompt
        headers = {"Authorization": f"Bearer {self.api_key}"} if self.api_key else {}

        try:
            async with httpx.AsyncClient(timeout=self.timeout, transport=self._transport) as client:
                response = await client.post(url, files=files, data=data, headers=headers)
        except httpx.HTTPError as exc:
            raise BackendError(f"backend request to {url} failed: {exc}") from exc

        if response.is_error:
            # response.text, not just the status code, so the actual reason
            # the backend rejected the request (e.g. OpenAI's own error
            # message) is visible instead of a generic "400 Bad Request".
            raise BackendError(
                f"backend returned HTTP {response.status_code} for {url}: {response.text[:500]}"
            )

        try:
            payload = response.json()
        except ValueError as exc:
            raise BackendError(f"backend response was not JSON: {response.text[:200]!r}") from exc

        text = payload.get("text")
        if text is None:
            raise BackendError(f"backend response missing 'text' field: {payload!r}")
        return text
