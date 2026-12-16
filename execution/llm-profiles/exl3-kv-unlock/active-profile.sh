#!/usr/bin/env bash
# Activate the exl3-kv-unlock profile leg A or B (agreed window 2026-09-27).
# Usage: bash active-profile.sh A|B
#   leg A: KV pin 15.5G + util 0.90 (vs 9/25 window: 14G / 0.885)
#   leg B: KV pin 17.5G (calibrate from leg A capacity log) + util 0.90 + MNBT 2048
# Goal: unlock KV pool toward ~2x/500k (9/25 measured 631k = 1.26x).
set -euo pipefail
LEG=${1:?usage: active-profile.sh A|B}
DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export LLM_ROOT=$(cd "$DIR/../.." && pwd)
source "$LLM_ROOT/bin/llm-common.sh"

echo "[profile] activating $(basename "$DIR") leg $LEG"
llm_stop_all

KIT=$HOME/glm53-exl3-kit263
[ -f "$KIT/start.sh" ] || { echo "FATAL: $KIT missing"; exit 1; }
cp "$DIR/files/.env.leg$LEG" "$KIT/.env"
echo "[profile] installed .env.leg$LEG  (pin=$(grep -oE 'kv-cache-memory-bytes [0-9]+' "$KIT/.env" | head -1), util=$(grep -E '^GPU_MEM_UTIL' "$KIT/.env" | head -1))"

cd "$KIT"
nohup bash start.sh > /tmp/exl3-serve.log 2>&1 &
echo "[profile] launcher pid $!"
llm_record_active "$DIR"
echo "[profile] boot ~9-10min; poll: grep -E 'GPU KV cache size|kv-capacity|startup complete' /tmp/exl3-serve.log; health :18888"
echo "[profile] then: bash $DIR/run-gates.sh"
