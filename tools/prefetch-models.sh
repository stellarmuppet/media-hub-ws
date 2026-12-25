#!/usr/bin/env bash
# Prefetch candidate media-hub models into the Hugging Face cache (and Loom
# packages into cache/loom). Resumable: rerun the same command if the network
# drops; hf / loom-fetch reuse already-downloaded blobs.
#
# Usage:
#   tools/prefetch-models.sh [--dry-run] [tier ...]      (default tier: core)
#
# Tiers (approx download sizes):
#   core     locked v0 set: Qwen3-ASR-1.7B + 0.6B, Moonshine Streaming Tiny,
#            Pocket TTS (preset streaming)                          ~7 GB
#   bench    ASR alternatives: Cohere Transcribe 2 + Nano, Granite Speech 5.0
#            470M TurboCTC + 2B, Nemotron 3.5 ASR Streaming 0.6B, Parakeet
#            Realtime EOU 120M, Qwen3-ForcedAligner-0.6B, Confucius4-R2T2,
#            Kyutai STT 1B                                         ~28 GB
#   utility  Laya typed decisions, Smart Turn v3, FireRedVAD       ~1 GB
#   heavy    Voxtral Mini 4B Realtime 2602                         ~18 GB
#   chat     Qwen3.8-27B Loom package (preset chat)                large
#   all      core + bench + utility
#
# Gated repo: kyutai/pocket-tts. Before a real (non-dry-run) fetch, accept the
# terms at https://huggingface.co/kyutai/pocket-tts and authenticate:
#   .venv/bin/hf auth login            # or: export HF_TOKEN=...
#
# Environment: DRY=1 (same as --dry-run), MAX_WORKERS=4, RETRIES=4,
# HF_HUB_DOWNLOAD_TIMEOUT=60, WS=<workspace>, LOOM_CACHE=<dir>.
set -uo pipefail

WS="${WS:-/home/stella/media-hub-ws}"
HF="${HF:-$WS/.venv/bin/hf}"
LOOM_FETCH="${LOOM_FETCH:-$WS/.venv/bin/loom-fetch}"
LOOM_CACHE="${LOOM_CACHE:-$WS/cache/loom}"
LIB="${LIB:-https://raw.githubusercontent.com/ROCm/hrx-loom-library/main}"
MAX_WORKERS="${MAX_WORKERS:-4}"
RETRIES="${RETRIES:-4}"
HF_HUB_DOWNLOAD_TIMEOUT="${HF_HUB_DOWNLOAD_TIMEOUT:-60}"
export HF_HUB_DOWNLOAD_TIMEOUT
DRY="${DRY:-0}"
FAILED=0

usage() { sed -n '2,29p' "$0" | sed 's/^# \{0,1\}//'; }

fetch_hf() {
  local repo="$1" n=0
  if [ "$DRY" = 1 ]; then
    "$HF" download --dry-run "$repo"
    return
  fi
  until "$HF" download --max-workers "$MAX_WORKERS" "$repo"; do
    n=$((n + 1))
    if [ "$n" -ge "$RETRIES" ]; then
      echo "FAILED $repo (after $RETRIES attempts)" >&2
      FAILED=$((FAILED + 1))
      return 0
    fi
    echo "retry $n/$RETRIES: $repo" >&2
    sleep 5
  done
}

# fetch_loom <owner/repo> <preset> <output-name> [extra loom-fetch args...]
fetch_loom() {
  local card="$1" preset="$2" name="$3"
  shift 3
  local args=("$LIB/model/$card/model.json" --preset="$preset"
              --output="$LOOM_CACHE/$name" "$@")
  local n=0
  if [ "$DRY" = 1 ]; then
    "$LOOM_FETCH" "${args[@]}" --list
    return
  fi
  until "$LOOM_FETCH" "${args[@]}"; do
    n=$((n + 1))
    if [ "$n" -ge "$RETRIES" ]; then
      echo "FAILED $card (after $RETRIES attempts)" >&2
      FAILED=$((FAILED + 1))
      return 0
    fi
    echo "retry $n/$RETRIES: $card" >&2
    sleep 5
  done
}

tier_core() {
  fetch_hf Qwen/Qwen3-ASR-1.7B
  fetch_hf Qwen/Qwen3-ASR-0.6B
  fetch_loom moonshine-ai/moonshine-streaming-tiny streaming moonshine-streaming-tiny
  fetch_loom kyutai/pocket-tts streaming pocket-tts
}

tier_bench() {
  local r
  for r in \
    CohereLabs/cohere-transcribe-2.0 \
    CohereLabs/cohere-transcribe-2.0-nano \
    ibm-granite/granite-speech-5.0-470m-turboctc \
    ibm-granite/granite-speech-5.0-2b \
    nvidia/nemotron-3.5-asr-streaming-0.6b \
    nvidia/parakeet_realtime_eou_120m-v1 \
    Qwen/Qwen3-ForcedAligner-0.6B \
    netease-youdao/Confucius4-R2T2 \
    kyutai/stt-1b-en_fr
  do
    fetch_hf "$r"
  done
}

tier_utility() {
  local r
  for r in \
    convaiinnovations/laya-typed-decisions \
    pipecat-ai/smart-turn-v3 \
    FireRedTeam/FireRedVAD
  do
    fetch_hf "$r"
  done
}

tier_looms() {
  fetch_loom moonshine-ai/moonshine-streaming-tiny streaming moonshine-streaming-tiny
  fetch_loom kyutai/pocket-tts streaming pocket-tts
}

tier_chat() {
  fetch_loom Qwen/Qwen3.8-27B chat qwen3.8-27b
}

tier_heavy() {
  fetch_hf mistralai/Voxtral-Mini-4B-Realtime-2602
}

for arg in "$@"; do
  case "$arg" in
    -h|--help) usage; exit 0 ;;
    -n|--dry-run) DRY=1 ;;
  esac
done

TIERS=()
for arg in "$@"; do
  case "$arg" in
    -h|--help|-n|--dry-run) ;;
    *) TIERS+=("$arg") ;;
  esac
done
[ "${#TIERS[@]}" -gt 0 ] || TIERS=(core)

for tier in "${TIERS[@]}"; do
  echo "== $tier ==" >&2
  case "$tier" in
    core) tier_core ;;
    bench) tier_bench ;;
    utility) tier_utility ;;
    looms) tier_looms ;;
    chat) tier_chat ;;
    heavy) tier_heavy ;;
    all) tier_core; tier_bench; tier_utility ;;
    *) echo "unknown tier: $tier" >&2; usage >&2; exit 2 ;;
  esac
done

if [ "$FAILED" -gt 0 ]; then
  echo "$FAILED prefetch item(s) failed; rerun the same command to resume." >&2
  exit 1
fi
echo "prefetch complete (HF cache: ${HF_HOME:-$HOME/.cache/huggingface}/hub, Loom packages: $LOOM_CACHE)"
