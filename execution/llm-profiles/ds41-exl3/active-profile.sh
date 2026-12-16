#!/usr/bin/env bash
# Activate the DeepSeek-V4.1-Flash EXL3 (MiaAI DS4.1 kit, 2.9bpw) profile.
# Validated 2026-09-17 @119.6GiB; +2.0GiB BIOS headroom re-eval 2026-09-25 (paper).
# PORT 18890. NOTE: worker weights were archived to x570 on 09-20/21 — this
# script fails closed with the restore command if they are missing.
set -euo pipefail
DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
export LLM_ROOT=$(cd "$DIR/../.." && pwd)
# shellcheck source=../../bin/llm-common.sh
source "$LLM_ROOT/bin/llm-common.sh"

echo "[profile] activating $(basename "$DIR") (DS4.1-Flash EXL3 2.9bpw, :18890)"
llm_stop_all

KIT=$HOME/dsv41-eval/DeepSeek-v4.1-Flash-EXL3-2x-DGX-Sparks
[ -f "$KIT/start.sh" ] || { echo "FATAL: $KIT/start.sh missing"; exit 1; }
[ -d "$KIT/model" ] || { echo "FATAL: head weights missing at $KIT/model"; exit 1; }
[ -d "$KIT/engram-src" ] || { echo "FATAL: head engram missing at $KIT/engram-src"; exit 1; }

echo "[profile] checking worker weights (~414G, origin /home/admin/.cache/dsv41-flash-exl3)"
if ! ssh -n -o ConnectTimeout=8 admin@192.168.192.198 "test -d /home/admin/.cache/dsv41-flash-exl3 && [ -n \"\$(ls /home/admin/.cache/dsv41-flash-exl3 2>/dev/null)\" ]"; then
  cat >&2 <<'RESTORE'
FATAL: worker weights missing (archived 2026-09-21 to x570).
Restore FIRST (worker side, ~414G over LAN, ~1h):
  ssh admin@192.168.88.198
  rsync -a chriswang@192.168.88.75:/mnt/LLM/gb10-2-archive/dsv41-flash-exl3/ /home/admin/.cache/dsv41-flash-exl3/
Then re-activate this profile.
RESTORE
  exit 1
fi
echo "[profile] worker weights present"

if [ -f "$DIR/files/.env" ]; then
  cp "$DIR/files/.env" "$KIT/.env"
  echo "[profile] installed .env snapshot"
fi

echo "[profile] starting kit stack (log /tmp/dsv41-serve.log)"
cd "$KIT"
nohup bash start.sh > /tmp/dsv41-serve.log 2>&1 &
echo "[profile] launcher pid $!"

llm_record_active "$DIR"
echo "[profile] boot ~6 min; poll /tmp/dsv41-serve.log; health :18890"
echo "[profile] caution (paper-eval 2026-09-25): >32k single prefill historically crashed host memory at 119.6G;"
echo "           +2.0G gives ~2.8G margin — gate every window with the prefill ladder before trusting 32k+."
