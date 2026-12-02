"""Gateway configuration, read from environment variables.

Kept deliberately simple (no config file, no secrets store) to match the
v1 "simplified Python gateway" scope: one process, env-var config, meant to
be run by a developer on their own Mac pointing at a local vllm-omni
(vllm-metal) server they started separately per server/local-macos-setup.md.
"""

import os
from dataclasses import dataclass


@dataclass(frozen=True)
class Settings:
    backend_base_url: str
    backend_model: str
    backend_timeout_seconds: float


def load_settings() -> Settings:
    return Settings(
        backend_base_url=os.environ.get("OPENVOICE_BACKEND_URL", "http://127.0.0.1:8743"),
        backend_model=os.environ.get("OPENVOICE_BACKEND_MODEL", "Qwen3-ASR-0.6B"),
        backend_timeout_seconds=float(os.environ.get("OPENVOICE_BACKEND_TIMEOUT", "30")),
    )


settings = load_settings()
