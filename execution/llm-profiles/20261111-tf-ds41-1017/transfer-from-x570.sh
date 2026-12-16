#!/usr/bin/env bash
# Pull the DS-V4.1-Flash-1017 checkpoint + Engram tables from x570:/mnt/LLM/hf-dl into the head's
# HuggingFace cache layout, verify every file's size, then pre-copy Engram to the worker over the
# CX7 fabric (prepare.sh step 7 re-verifies; this just saves switch-window time).
# Run AFTER /mnt/LLM/hf-dl/ds41-1017.status reports verify=0. Idempotent (rsync --partial resumable).
set -euo pipefail
X570=chriswang@192.168.88.75          # LAN per policy (x570 transfers stay on LAN)
SRC=/mnt/LLM/hf-dl
HF="$HOME/.cache/huggingface"
CKPT_REV=45ee5d0fd106c94a3d77f721e09cbb2f50e5a16b
ENGRAM_REV=1bae0e1088993b9b82de08f59de5be5a34e42170
CKPT_DST="$HF/hub/models--Mia-AiLab--DeepSeek-V4.1-Flash-1017-EXL3-EAQ-v1-2.9-bpw/snapshots/$CKPT_REV"
ENG_DST="$HF/hub/models--deepseek-ai--DeepSeek-V4.1-Flash-1017/snapshots/$ENGRAM_REV"
WORKER=admin@192.168.192.198          # fabric per transfer policy
W_ENGRAM=/home/admin/.cache/dsv41-tensorfold/engram-1bae0e10
log(){ echo "[transfer-ds41] $*"; }

# wait for the x570 download to be done if it is still running
if ssh -o ConnectTimeout=8 "$X570" "pgrep -f 'aria2c.*ds41' >/dev/null 2>&1"; then
  log "x570 download still running; waiting (poll ds41-1017.status, or rerun this later)"
  exit 1
fi
grep -q "verify=0" <(ssh "$X570" "cat $SRC/ds41-1017.status") || { log "x570 status does not show verify=0"; exit 1; }

mkdir -p "$CKPT_DST" "$ENG_DST"
log "pulling checkpoint (196 GiB) x570 -> head"
rsync -a --partial --info=progress2 "$X570:$SRC/DeepSeek-V4.1-Flash-1017-EXL3-EAQ-v1-2.9-bpw/" "$CKPT_DST/"
log "pulling Engram tables (189 GiB) x570 -> head"
rsync -a --partial --info=progress2 "$X570:$SRC/DeepSeek-V4.1-Flash-1017/" "$ENG_DST/"

log "verifying every file's size against the HF listing"
scp -q "$X570:$SRC/ckpt.sel.json" "$X570:$SRC/engram.sel.json" /tmp/
export CKPT_DST ENG_DST
python3 - <<'PYEOF'
import json, os, sys
bad = 0
for sel, d in (("/tmp/ckpt.sel.json", os.environ.get("CKPT_DST")), ("/tmp/engram.sel.json", os.environ.get("ENG_DST"))):
    for e in json.load(open(sel)):
        f = os.path.join(d, e["path"])
        ok = os.path.isfile(f) and os.path.getsize(f) == e["size"]
        if not ok:
            print("BAD:", e["path"], os.path.getsize(f) if os.path.exists(f) else "missing", "!=", e["size"]); bad += 1
sys.exit(1 if bad else 0)
PYEOF
log "sizes verified"

mkdir -p "$HF/hub/models--Mia-AiLab--DeepSeek-V4.1-Flash-1017-EXL3-EAQ-v1-2.9-bpw/refs" \
         "$HF/hub/models--deepseek-ai--DeepSeek-V4.1-Flash-1017/refs"
printf %s "$CKPT_REV"  > "$HF/hub/models--Mia-AiLab--DeepSeek-V4.1-Flash-1017-EXL3-EAQ-v1-2.9-bpw/refs/main"
printf %s "$ENGRAM_REV" > "$HF/hub/models--deepseek-ai--DeepSeek-V4.1-Flash-1017/refs/main"

log "pre-copying Engram tables to the worker over fabric (~12 min; prepare step 7 re-verifies)"
ssh "$WORKER" "mkdir -p $W_ENGRAM"
rsync -a --partial --info=progress2 "$ENG_DST/" "$WORKER:$W_ENGRAM/"
log "DONE: checkpoint + Engram in the head's HF cache; Engram pre-copied to the worker"
log "next: bash $HOME/project/dsv41-1017-tf/scripts/prepare.sh   (image build + kit + rank-cache + worker files; needs a quiet host -- it stops nothing but the Zig build wants memory)"
