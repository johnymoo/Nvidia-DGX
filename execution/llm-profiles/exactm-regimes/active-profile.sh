#!/usr/bin/env bash
# Activate the exactm-regimes validation profile (run only in an agreed window).
# Change vs production B3: ONLY a bind-mounted patched b12x_blockscaled.py that
# pre-declares exact-M regimes 2..24, so adaptive/per-batch-k decode M values
# (3,5,9,10,20 in the 658-warning boot) stop falling into the slower capacity
# regime. Recipe + all other launcher patches identical -> single variable.
set -euo pipefail
DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export LLM_ROOT=$(cd "$DIR/../.." && pwd)
# shellcheck source=../bin/llm-common.sh
source "$LLM_ROOT/bin/llm-common.sh"

echo "[profile] activating $(basename "$DIR")"
llm_stop_all

for f in "$DIR"/files/*; do
  [ -e "$f" ] || continue
  case "$(basename "$f")" in
    glm-5.3-flash.yaml) cp "$f" "$HOME/glm53-nvfp4-eval/spark-vllm-docker/recipes/glm-5.3-flash.yaml"
                        echo "[profile] installed recipe $(basename "$f")" ;;
    launch-cluster.sh)  cp "$f" "$HOME/glm53-nvfp4-eval/spark-vllm-docker/launch-cluster.sh"
                        echo "[profile] installed launch-cluster.sh (+local patch 5: exactm bind mount)" ;;
    launch-cluster.sh.orig) : ;;
    b12x_blockscaled.py)
        mkdir -p "$HOME/nvfp4-patches"
        cp "$f" "$HOME/nvfp4-patches/b12x_blockscaled.py"
        ssh -n admin@192.168.192.198 "mkdir -p /home/admin/nvfp4-patches"
        rsync -a "$f" admin@192.168.192.198:/home/admin/nvfp4-patches/b12x_blockscaled.py
        echo "[profile] staged patched b12x_blockscaled.py on both ranks" ;;
    *) echo "[profile] WARN: unknown payload $(basename "$f"), skipped" ;;
  esac
done

ENVF="$HOME/glm53-nvfp4-eval/spark-vllm-docker/.env"
if ! grep -q "^B12X_EXACTM_PATCH_FILE=" "$ENVF"; then
  cp "$ENVF" "$ENVF.pre-exactm"
  cat >>"$ENVF" <<'ENVEOF'
B12X_EXACTM_PATCH_FILE="/home/chriswang/nvfp4-patches/b12x_blockscaled.py"
B12X_EXACTM_PATCH_FILE_WORKER="/home/admin/nvfp4-patches/b12x_blockscaled.py"
ENVEOF
  echo "[profile] .env: appended B12X_EXACTM_PATCH_FILE(_WORKER) (backup: .env.pre-exactm)"
fi

echo "[profile] starting stack (hardened start: reaping wait + weight checks)"
bash "$HOME/glm53-nvfp4-eval/start-nvfp4.sh"

llm_record_active "$DIR"
echo "[profile] done — boot ~6 min; poll: grep -E 'KV cache size|startup complete' /tmp/nvfp4-serve.log"
echo "[profile] then: bash $DIR/run-gates.sh"
