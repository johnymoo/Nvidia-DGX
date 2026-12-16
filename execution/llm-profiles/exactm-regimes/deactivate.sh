#!/usr/bin/env bash
# Roll back to production profile 20260925T1511-b3-adaptive-k: strip the exactm
# wiring (.env keys, launcher local patch 5, patch files on both ranks).
set -euo pipefail
DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export LLM_ROOT=$(cd "$DIR/../.." && pwd)
source "$LLM_ROOT/bin/llm-common.sh"
llm_stop_all
ENVF="$HOME/glm53-nvfp4-eval/spark-vllm-docker/.env"
sed -i.bak-exactm '/^B12X_EXACTM_PATCH_FILE/d' "$ENVF"
cp "$DIR/files/launch-cluster.sh.orig" "$HOME/glm53-nvfp4-eval/spark-vllm-docker/launch-cluster.sh"
rm -f "$HOME/nvfp4-patches/b12x_blockscaled.py"
ssh -n admin@192.168.192.198 "rm -f /home/admin/nvfp4-patches/b12x_blockscaled.py" || true
echo "[rollback] exactm wiring removed; reactivating production B3"
bash "$LLM_ROOT/profiles/20260925T1511-b3-adaptive-k/active-profile.sh"
