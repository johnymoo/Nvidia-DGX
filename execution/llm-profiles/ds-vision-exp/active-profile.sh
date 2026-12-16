#!/usr/bin/env bash
# Activate the DeepSeek-V4-Flash-Vision-Exp (DSpark fork) profile.
# The original production stack 2026-08-19 → 2026-09-21: dspark-vllm-gx10 image,
# TP=2 over CX7, API :8890, revision 86f746b. Mutual exclusion enforced.
set -euo pipefail
DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export LLM_ROOT=$(cd "$DIR/../.." && pwd)
# shellcheck source=../../bin/llm-common.sh
source "$LLM_ROOT/bin/llm-common.sh"

echo "[profile] activating $(basename "$DIR") (DS Vision-Exp, dspark fork, :8890)"
llm_stop_all

DS=$HOME/dspark-vision
[ -x "$DS/start-deepseek-v4-flash-dspark.sh" ] || { echo "FATAL: $DS start script missing"; exit 1; }
if [ -f "$DIR/files/.env.dspark" ]; then
  cp "$DIR/files/.env.dspark" "$DS/.env.dspark"
  echo "[profile] installed audited .env.dspark snapshot (rev $(grep -m1 DSPARK_REVISION "$DS/.env.dspark" | cut -d= -f2 | cut -c1-9))"
fi

echo "[profile] starting DS stack (log /tmp/dspark-serve.log)"
cd "$DS"
nohup bash start-deepseek-v4-flash-dspark.sh > /tmp/dspark-serve.log 2>&1 &
echo "[profile] launcher pid $!"

llm_record_active "$DIR"
echo "[profile] boot ~4-5 min warm; poll: tail /tmp/dspark-serve.log; health :8890; verify: bash $DS/status-deepseek-v4-flash-dspark.sh"
