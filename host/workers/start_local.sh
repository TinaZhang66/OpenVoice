#!/bin/bash
# Start OpenVoice phase 1 on this Mac: the local model workers and the host. Idempotent: anything already
# answering is left alone. Ports:
#   8100 Qwen3-ASR-1.7B (speech, accurate)    8103 the same with a 4-bit decoder (speech, fast)
#   8101 Qwen3-4B-Instruct 4-bit (clean-up, translation, respond; tool calling enabled)
#   8102 optional translation model: MT_MODEL=mlx-community/Hy-MT2-7B-4bit (+5.4 GB)
#   8765 the host (API + /demo page)
# Needs vllm-metal (docs/subsystems/model-workers.md) and a venv with host/requirements.txt (GW_PY).
# Respond-mode lookups stay off unless OPENVOICE_TOOLS=1 (they send the query off the device).
set -uo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
W=${OPENVOICE_WORK:-$HOME/openvoice-work}
VLLM=${VLLM:-$W/vllm-metal/.venv-vllm-metal/bin}
GW_PY=${GW_PY:-$ROOT/.venv/bin/python}
MT_MODEL=${MT_MODEL:-none}
LOGS=${LOGS:-$W/logs}; mkdir -p "$LOGS"
up() { curl -s -m 2 -o /dev/null -w '%{http_code}' "$1" | grep -q 200; }
start() { nohup "$@" < /dev/null & }
CACHE="OPENVOICE_MLX_CACHE_MIB=128 PYTHONPATH=$ROOT/host/workers/mlx_cache_profile"  # halves ASR memory (T13)

ASR_PID=""
up 127.0.0.1:8100/v1/models || { start env $CACHE "$VLLM/vllm" serve Qwen/Qwen3-ASR-1.7B --host 127.0.0.1 --port 8100 \
  > "$LOGS/asr.log" 2>&1; ASR_PID=$!; }
up 127.0.0.1:8101/v1/models || start "$VLLM/vllm" serve mlx-community/Qwen3-4B-Instruct-2507-4bit --host 127.0.0.1 --port 8101 \
  --max-model-len 4096 --max-num-seqs 1 --kv-cache-memory-bytes 1073741824 --enable-auto-tool-choice --tool-call-parser hermes \
  > "$LOGS/llm.log" 2>&1

# The fast model is quantised from the accurate model's checkpoint, which the 8100 server downloads on its first
# start. Wait until 8100 answers (the download is then complete) before quantising, or the snapshot is not there yet.
Q4=$W/models/qwen3-asr-1.7b-q4
if [ ! -f "$Q4/model.safetensors" ]; then
  echo "Waiting for Qwen3-ASR-1.7B (the first start downloads it: several minutes)..."
  until up 127.0.0.1:8100/v1/models; do
    if [ -n "$ASR_PID" ] && ! kill -0 "$ASR_PID" 2>/dev/null; then echo "The ASR server exited; see $LOGS/asr.log" >&2; break; fi
    sleep 3
  done
  SRC=$(ls -d "$HOME"/.cache/huggingface/hub/models--Qwen--Qwen3-ASR-1.7B/snapshots/*/ 2>/dev/null | head -1)
  if [ -n "$SRC" ]; then
    echo "Quantising the fast ASR model (once)..."
    mkdir -p "$W/models"; rm -rf "$Q4"  # quantize_asr.py refuses an existing folder, e.g. one left by an interrupted run
    "$VLLM/python" "$ROOT/host/workers/quantize_asr.py" "$SRC" "$Q4" 4 > "$LOGS/quantize.log" 2>&1 \
      || echo "Quantising failed; see $LOGS/quantize.log" >&2
  else
    echo "Qwen3-ASR-1.7B is not in the Hugging Face cache; the fast ASR model is skipped" >&2
  fi
fi
FAST=0; [ -f "$Q4/model.safetensors" ] && FAST=1
[ "$FAST" = 0 ] || up 127.0.0.1:8103/v1/models || start env $CACHE "$VLLM/vllm" serve "$Q4" \
  --served-model-name Qwen3-ASR-1.7B-4bit --host 127.0.0.1 --port 8103 > "$LOGS/asr-fast.log" 2>&1
MT_ENV=""
if [ "$MT_MODEL" != none ]; then
  up 127.0.0.1:8102/v1/models || start "$VLLM/vllm" serve "$MT_MODEL" --host 127.0.0.1 --port 8102 \
    --max-model-len 4096 --max-num-seqs 1 --kv-cache-memory-bytes 1073741824 > "$LOGS/mt.log" 2>&1
  MT_ENV="OPENVOICE_MT_URL=http://127.0.0.1:8102 OPENVOICE_MT_MODEL=$MT_MODEL"
fi

echo "Loading models (first start takes 1-3 min)..."
for i in $(seq 1 100); do
  up 127.0.0.1:8100/v1/models && { [ "$FAST" = 0 ] || up 127.0.0.1:8103/v1/models; } && up 127.0.0.1:8101/v1/models \
    && { [ "$MT_MODEL" = none ] || up 127.0.0.1:8102/v1/models; } && break
  sleep 3
done

cd "$ROOT"
up 127.0.0.1:8765/v1/capabilities || start env $MT_ENV OPENVOICE_LLM_MODEL=mlx-community/Qwen3-4B-Instruct-2507-4bit \
  OPENVOICE_ASR_FAST_URL=http://127.0.0.1:8103 OPENVOICE_ASR_FAST_MODEL=Qwen3-ASR-1.7B-4bit \
  ${OPENVOICE_TOOLS:+OPENVOICE_TOOLS=$OPENVOICE_TOOLS} "$GW_PY" -m host.sessions > "$LOGS/host.log" 2>&1
for i in $(seq 1 20); do up 127.0.0.1:8765/v1/capabilities && break; sleep 1; done
curl -s 127.0.0.1:8765/v1/health; echo
echo "Demo page: http://127.0.0.1:8765/demo"
