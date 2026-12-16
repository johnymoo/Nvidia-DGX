#!/usr/bin/env bash
# Activate the EXL3 450k retention-window profile (mutual exclusion enforced).
# Diff vs NVFP4 profiles: installs files/.env into ~/glm53-exl3-kit263 and
# starts the MiaAI kit stack (start.sh boots head+worker compose, port 18888).
set -euo pipefail
DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export LLM_ROOT=$(cd "$DIR/../.." && pwd)
# shellcheck source=../../bin/llm-common.sh
source "$LLM_ROOT/bin/llm-common.sh"

echo "[profile] activating $(basename "$DIR") (EXL3 450k + retention 0/0)"
llm_stop_all

KIT=$HOME/glm53-exl3-kit263
[ -f "$KIT/start.sh" ] || { echo "FATAL: $KIT missing — run prep first"; exit 1; }
cp "$DIR/files/.env" "$KIT/.env"
echo "[profile] installed .env ($(grep -cE '^GLM53_APC_RETENTION_INTERVAL' "$KIT/.env") retention knobs set)"

echo "[profile] starting kit stack (log /tmp/exl3-serve.log; first boot may rebuild image if stamp drifted)"
cd "$KIT"
nohup bash start.sh > /tmp/exl3-serve.log 2>&1 &
echo "[profile] launcher pid $!"

llm_record_active "$DIR"
echo "[profile] boot ~9 min; poll: grep -E 'GPU KV cache size|startup complete|retention' /tmp/exl3-serve.log; health :18888"
