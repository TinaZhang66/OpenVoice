#!/usr/bin/env bash
# Puts the model runtime, vllm-metal, into an app bundle that already has
# the host (bundle-host.sh), so the app can run the model servers itself
# (#142):
#   ./scripts/bundle-runtime.sh <OpenVoice.app>
# Contents/Resources/runtime/site-packages gets vLLM's macOS wheel and
# vllm-metal's release wheel, at the versions below, and what they need,
# as released before RESOLVED_BEFORE, so a rebuild resolves the same way.
# They run on the host's Python:
#   python3 -s -m vllm.entrypoints.cli.main serve …
# with PYTHONPATH=runtime/site-packages, as host/workers/start_local.sh does
# with its own vllm-metal. About 1.8 GB; cached in .build/runtime-cache.
set -euo pipefail

cd "$(dirname "$0")/.."
APP="$1"
VLLM_METAL=0.34.0
VLLM=0.34.0
RESOLVED_BEFORE=2026-12-08T00:00:00Z
WHEELS=(
    "https://github.com/vllm-project/vllm/releases/download/v$VLLM/vllm-$VLLM%2Bcpu-cp38-abi3-macosx_11_0_arm64.whl"
    "https://github.com/vllm-project/vllm-metal/releases/download/v$VLLM_METAL/vllm_metal-$VLLM_METAL-cp312-cp312-macosx_15_0_arm64.whl"
)

PYTHON="$APP/Contents/Resources/host/python/bin/python3"
if [ ! -x "$PYTHON" ]; then
    echo "error: $APP has no host Python: run scripts/bundle-host.sh first." >&2
    exit 1
fi

KEY="$(echo "$VLLM $VLLM_METAL $RESOLVED_BEFORE" | shasum -a 256 | cut -c1-16)"
CACHE=".build/runtime-cache/$KEY"
if [ ! -d "$CACHE" ]; then
    echo "==> vllm-metal $VLLM_METAL (about 1.8 GB, once)"
    rm -rf .build/runtime-cache
    WORK=".build/runtime-cache/work"
    mkdir -p "$WORK"
    uv pip install --quiet --python "$PYTHON" --target "$WORK/site-packages" \
        --exclude-newer "$RESOLVED_BEFORE" "${WHEELS[@]}"
    # The signed bundle is read-only: compile now, or every start compiles.
    "$PYTHON" -m compileall -q -j 0 "$WORK/site-packages" >/dev/null 2>&1 || true
    mv "$WORK" "$CACHE"
fi

DEST="$APP/Contents/Resources/runtime"
rm -rf "$DEST"
mkdir -p "$DEST"
cp -R "$CACHE/site-packages" "$DEST/"

# It loads: vLLM finds the Metal platform vllm-metal registers.
PYTHONPATH="$DEST/site-packages" "$PYTHON" -s -c \
    "from vllm.platforms import current_platform as p; assert 'metal' in type(p).__name__.lower(), p" 2>/dev/null \
    || { echo "error: vLLM in the bundle doesn't find vllm-metal's platform" >&2; exit 1; }
du -sh "$DEST" | sed 's/^/==> runtime bundled: /'
