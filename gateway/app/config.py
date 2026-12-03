"""Gateway configuration, read from environment variables.

Kept deliberately simple (no config file, no secrets store) to match the
v1 "simplified Python gateway" scope: one process, env-var config, meant to
be run by a developer on their own Mac pointing at a local vllm-omni
(vllm-metal) server they started separately per server/local-macos-setup.md.
"""

from __future__ import annotations  # PEP 604 `X | None` needs this on Python < 3.10

import os
from dataclasses import dataclass


@dataclass(frozen=True)
class Settings:
    backend_base_url: str
    backend_model: str
    backend_timeout_seconds: float
    backend_api_key: str | None
    translate_backend_url: str
    translate_model: str
    translate_api_key: str | None


def load_settings() -> Settings:
    backend_base_url = os.environ.get("OPENVOICE_BACKEND_URL", "http://127.0.0.1:8743")
    backend_api_key = os.environ.get("OPENVOICE_BACKEND_API_KEY")
    return Settings(
        backend_base_url=backend_base_url,
        backend_model=os.environ.get("OPENVOICE_BACKEND_MODEL", "Qwen3-ASR-0.6B"),
        backend_timeout_seconds=float(os.environ.get("OPENVOICE_BACKEND_TIMEOUT", "30")),
        backend_api_key=backend_api_key,
        # Translation defaults to the same server/key as transcription —
        # most setups (one cloud API key) use one provider for both. Only
        # set these separately if translation should hit a different
        # OpenAI-chat-completions-compatible server.
        translate_backend_url=os.environ.get("OPENVOICE_TRANSLATE_URL", backend_base_url),
        translate_model=os.environ.get("OPENVOICE_TRANSLATE_MODEL", "gpt-4o-mini"),
        translate_api_key=os.environ.get("OPENVOICE_TRANSLATE_API_KEY", backend_api_key),
    )


settings = load_settings()
