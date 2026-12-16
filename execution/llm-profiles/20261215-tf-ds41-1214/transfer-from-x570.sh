#!/usr/bin/env bash
# Pull the DS-V4.1-Flash-1214 weights from x570:/mnt/LLM/deepseek onto the head's NVMe, verify, then pre-copy the
# checkpoint to the worker over the CX7 fabric (prepare.sh step 3 rsyncs it again with --delete; this saves window time).
#   checkpoint: x570:/mnt/LLM/deepseek/DeepSeek-V4.1-Flash-1214-EXL3-v3-2.9bpw (HF Mia-AiLab @ d6b31baf, 198 GiB)
#               -> ~/models/hf/DeepSeek-V4.1-Flash-1214-EXL3-v3-2.9bpw (MODEL_DIR)
#   Engram:     x570:/mnt/LLM/deepseek/DeepSeek-V4.1-Flash-1214/{config.json,model.safetensors.index.json,model-0004{7,8}-of-00048}
#               (ModelScope full download; shard sha256 == HF deepseek-ai/DeepSeek-V4.1-Flash-1214 @ 1589ebaa, 189 GiB)
#               -> ~/.cache/huggingface/hub/models--deepseek-ai--DeepSeek-V4.1-Flash-1214/snapshots/1589ebaa.../ (where prepare.sh looks)
# Does NOT stop or start anything. Disk/network only, but it is ~390 GiB of reads into a unified-memory host: run it when the
# serving load is light. Idempotent / resumable (rsync --partial). Worker pre-copy can be skipped with SKIP_WORKER=1.
set -euo pipefail
X570=chriswang@192.168.88.75
SRC=/mnt/LLM/deepseek
L=/mnt/LLM/_logs/dsv41-1214
VARIANT="${VARIANT:-stock}"   # derisked: only its checkpoint (Engram 47/48 are shared and already on the head)
case "$VARIANT" in
  stock)    M=DeepSeek-V4.1-Flash-1214-EXL3-v3-2.9bpw;          SEL=ckpt.sel.json;     STATUS=ckpt.status ;;
  derisked) M=DeepSeek-V4.1-Flash-1214-DERISKED-EXL3-v3-2.9bpw; SEL=derisked.sel.json; STATUS=derisked.status ;;
  *) echo "VARIANT must be stock or derisked" >&2; exit 1 ;;
esac
MODEL_DIR="$HOME/models/hf/$M"
ENGRAM_REV=1589ebaad349c28fa53ee02584ff0b48c1728522
HUB="$HOME/.cache/huggingface/hub/models--deepseek-ai--DeepSeek-V4.1-Flash-1214"
ENG_DST="$HUB/snapshots/$ENGRAM_REV"
WORKER=admin@192.168.192.198          # fabric address
W_MODEL_DIR=/home/admin/models/hf/$M
log(){ echo "[transfer-ds41-1214] $*"; }

# 1. x570 side must be complete
st=$(ssh "$X570" "tail -1 $L/$STATUS 2>/dev/null" || true)
grep -q "aria2=0 verify=0" <<<"$st" || { log "checkpoint download not finished/verified on x570 ($L/$STATUS: ${st:-missing}); rerun later"; exit 1; }
if [[ "$VARIANT" == stock ]] && ssh "$X570" "pgrep -f 'modelscope download --model deepseek-ai/DeepSeek-V4.1-Flash-1214' >/dev/null"; then
  log "ModelScope base download still running on x570; rerun later"; exit 1
fi
[[ "$VARIANT" == derisked ]] || for f in model-00047-of-00048.safetensors:101535150936 model-00048-of-00048.safetensors:101537926640; do
  n=${f%%:*}; want=${f##*:}
  have=$(ssh "$X570" "stat -c %s $SRC/DeepSeek-V4.1-Flash-1214/$n 2>/dev/null" || echo 0)
  [[ "$have" == "$want" ]] || { log "x570 $n is $have bytes, want $want"; exit 1; }
done

# 2. checkpoint -> head
mkdir -p "$MODEL_DIR"
log "pulling checkpoint (198 GiB) x570 -> $MODEL_DIR"
rsync -a --partial --info=progress2 --exclude '*.aria2' --exclude '.cache' "$X570:$SRC/$M/" "$MODEL_DIR/"
scp -q "$X570:$L/$SEL" /tmp/ds41-1214-ckpt.sel.json
python3 - "$MODEL_DIR" <<'PY'
import json, os, sys
d = sys.argv[1]; bad = 0
for e in json.load(open("/tmp/ds41-1214-ckpt.sel.json")):
    f = os.path.join(d, e["path"])
    if not os.path.isfile(f) or os.path.getsize(f) != e["size"]:
        print("BAD", e["path"]); bad += 1
print("checkpoint sizes:", "OK" if not bad else f"{bad} bad"); sys.exit(1 if bad else 0)
PY

if [[ "$VARIANT" == stock ]]; then
# 3. Engram source shards -> head HF cache layout (prepare.sh: engram_cache_dir/snapshots/<ENGRAM_REVISION>)
mkdir -p "$ENG_DST" "$HUB/refs"
log "pulling Engram source shards 47/48 (189 GiB) x570 -> $ENG_DST"
rsync -a --partial --info=progress2 \
  "$X570:$SRC/DeepSeek-V4.1-Flash-1214/config.json" "$X570:$SRC/DeepSeek-V4.1-Flash-1214/model.safetensors.index.json" \
  "$X570:$SRC/DeepSeek-V4.1-Flash-1214/model-00047-of-00048.safetensors" "$X570:$SRC/DeepSeek-V4.1-Flash-1214/model-00048-of-00048.safetensors" \
  "$ENG_DST/"
printf %s "$ENGRAM_REV" > "$HUB/refs/main"
[[ $(stat -c %s "$ENG_DST/model-00047-of-00048.safetensors") == 101535150936 && $(stat -c %s "$ENG_DST/model-00048-of-00048.safetensors") == 101537926640 ]] \
  || { log "Engram shard sizes wrong after copy"; exit 1; }
if [[ "${VERIFY_SHA:-1}" == 1 ]]; then
  log "sha256 of Engram shards 47/48 (~10 min)"
  ( cd "$ENG_DST" && printf '%s  %s\n' d2f2b00b1913d0c508acee1c04051c648ce9dcf4e0328702fc5f0ed4d14dc7bf model-00047-of-00048.safetensors \
                                       56f2a0e34e77d02ced3a9a25569283b1836dd0480faeb5c26811d9fdb70e9ead model-00048-of-00048.safetensors | sha256sum -c - )
fi

fi
# 4. checkpoint -> worker over fabric (prepare step 3 re-syncs and verifies)
if [[ "${SKIP_WORKER:-0}" != 1 ]]; then
  log "pre-copying checkpoint to the worker over fabric ($WORKER:$W_MODEL_DIR)"
  ssh "$WORKER" "mkdir -p $W_MODEL_DIR"
  rsync -a --partial --info=progress2 "$MODEL_DIR/" "$WORKER:$W_MODEL_DIR/"
fi
log "DONE ($VARIANT). Switch (only when ordered): VARIANT=$VARIANT bash ~/project/LLM/profiles/20261215-tf-ds41-1214/active-profile.sh"
