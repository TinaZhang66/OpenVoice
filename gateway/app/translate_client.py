"""HTTP client for an OpenAI-chat-completions-style text translation step.

Used only when a client requests a non-empty `target_language` on
`/v1/transcribe`. Assumes the configured backend speaks the OpenAI chat
completions API (`POST /v1/chat/completions`, `{"model", "messages"}` in,
`{"choices": [{"message": {"content": ...}}]}` out) since that's the
convention OpenAI and most self-hosted LLM servers (vllm, ollama, etc.)
follow.
"""

from __future__ import annotations  # PEP 604 `X | None` needs this on Python < 3.10

import httpx


class TranslateError(Exception):
    """Raised when the translation backend can't be reached or returns
    something we don't understand."""


class TranslateClient:
    def __init__(
        self,
        base_url: str,
        model: str,
        timeout: float = 30.0,
        api_key: str | None = None,
        transport: httpx.AsyncBaseTransport | None = None,
    ):
        self.base_url = base_url.rstrip("/")
        self.model = model
        self.timeout = timeout
        self.api_key = api_key
        self._transport = transport

    async def translate(self, text: str, target_language: str, model: str | None = None) -> str:
        url = f"{self.base_url}/v1/chat/completions"
        payload = {
            "model": model or self.model,
            "messages": [
                {
                    "role": "system",
                    "content": (
                        f"Translate the user's message into {target_language}. "
                        "Reply with only the translation, nothing else."
                    ),
                },
                {"role": "user", "content": text},
            ],
        }
        headers = {"Authorization": f"Bearer {self.api_key}"} if self.api_key else {}

        try:
            async with httpx.AsyncClient(timeout=self.timeout, transport=self._transport) as client:
                response = await client.post(url, json=payload, headers=headers)
        except httpx.HTTPError as exc:
            raise TranslateError(f"translate request to {url} failed: {exc}") from exc

        if response.is_error:
            raise TranslateError(
                f"translate backend returned HTTP {response.status_code} for {url}: {response.text[:500]}"
            )

        try:
            data = response.json()
            return data["choices"][0]["message"]["content"].strip()
        except (ValueError, KeyError, IndexError, TypeError) as exc:
            raise TranslateError(f"translate response had unexpected shape: {response.text[:200]!r}") from exc
