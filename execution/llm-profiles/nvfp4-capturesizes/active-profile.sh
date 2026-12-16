#!/usr/bin/env bash
# Activate the nvfp4-capturesizes validation profile (agreed window 2026-09-27).
# Single variable vs production B3: explicit --cudagraph-capture-sizes covering
# the adaptive-k M values (3,5,9,10,12,20) that currently replay padded/piecewise.
# Everything else byte-identical to the live B3 recipe.
set -euo pipefail
DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export LLM_ROOT=$(cd "$DIR/../.." && pwd)
source "$LLM_ROOT/bin/llm-common.sh"

echo "[profile] activating $(basename "$DIR")"
llm_stop_all

cp "$DIR/files/glm-5.3-flash.yaml" "$HOME/glm53-nvfp4-eval/spark-vllm-docker/recipes/glm-5.3-flash.yaml"
echo "[profile] installed recipe (+cudagraph-capture-sizes)"

echo "[profile] starting stack (hardened start)"
bash "$HOME/glm53-nvfp4-eval/start-nvfp4.sh"
llm_record_active "$DIR"
echo "[profile] done — boot ~4-7min (capture phase +6 graphs); poll: grep -E 'KV cache size|startup complete' /tmp/nvfp4-serve.log"
echo "[profile] then: bash $DIR/run-gates.sh"
