#!/usr/bin/env bash
# Activate this LLM serving profile on gb10.
# Pattern: stop ALL known inference stacks (mutual exclusion) -> install this
# profile's payload -> start via the canonical hardened start -> record ACTIVE.
# Each profile dir layout:
#   active-profile.sh   this script (copy, identical across profiles)
#   files/              payload: glm-5.3-flash.yaml, launch-cluster.sh (optional)
#   results/            bench JSONs + boot-log excerpts for this profile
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
                        echo "[profile] installed launch-cluster.sh" ;;
    *) echo "[profile] WARN: unknown payload $(basename "$f"), skipped" ;;
  esac
done

echo "[profile] starting stack (hardened start: reaping wait + weight checks)"
bash "$HOME/glm53-nvfp4-eval/start-nvfp4.sh"

llm_record_active "$DIR"
echo "[profile] done — boot takes ~6 min; poll: grep -E 'KV cache size|startup complete' /tmp/nvfp4-serve.log"
