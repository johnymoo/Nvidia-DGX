#!/usr/bin/env bash
# Launch the DS-V4.1-Flash-1017 stack with docker compose (replaces upstream start.sh).
# Semantics kept from upstream start.sh: rank 1 (worker) first, then rank 0 (serves :8890);
# readiness wait (WAIT_TIMEOUT, default 2400s); smoke test. No SPLIT retry / refit needed --
# the Zig engine's rank 1 retries its connect itself (TF_DS_CONNECT_S) and MIN_AVAIL_GIB
# gates the window up front. memguard (memory guard, kills a rank near the floor) is started
# on both Sparks after launch, stopped by compose-down.sh.
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/compose" && pwd)"
KIT="$HOME/project/dsv41-1017-tf"
PROFILE=20261111-tf-ds41-1017
PROJECT=tf-ds41
IMAGE=tensorfold-dsv41:exl3-tp2-8a98ae503d85
CONTAINER=dsv41-1017-exl3-tf
SERVED=DeepSeek-V4.1-Flash-1017
WORKER_DH=ssh://admin@192.168.88.198
WORKER_SSH="ssh -o BatchMode=yes -o ConnectTimeout=10 admin@192.168.88.198"
PORT=8890
URL=http://127.0.0.1:$PORT
WAIT_TIMEOUT="${WAIT_TIMEOUT:-2400}"
MIN_AVAIL_GIB="${MIN_AVAIL_GIB:-112}"
HF_HEAD="$HOME/.cache/huggingface"
MODEL_REV=45ee5d0fd106c94a3d77f721e09cbb2f50e5a16b
ENGRAM_REV=1bae0e1088993b9b82de08f59de5be5a34e42170
ABLIT_REV=0bdc2036113c4fdda38ef6005b3cbc0bc0dfa0f0
ABLIT="${ABLIT:-0}"                                   # 1: the drowzeys overlay variant (prepare must have run with ABLIT=1)
W_ENGRAM=/home/admin/.cache/dsv41-tensorfold/engram-1bae0e10
NFS_VOLUME=dsv41-1017-exl3-hf
if [[ "$ABLIT" == 1 ]]; then
  DATA_SUB=tensorfold-dsv41/45ee5d0f-ablit-0bdc2036   # config.sh: DATA_SUB += -ablit-<rev8>
  W_CACHE=/home/admin/.cache/dsv41-tensorfold/rank-cache-45ee5d0f-ablit-0bdc2036
  HEAD_YML=compose.head.ablit.yml; WORKER_YML=compose.worker.ablit.yml
  VARIANT="ablit"
else
  DATA_SUB=tensorfold-dsv41/45ee5d0f
  W_CACHE=/home/admin/.cache/dsv41-tensorfold/rank-cache-45ee5d0f
  HEAD_YML=compose.head.yml; WORKER_YML=compose.worker.yml
  VARIANT="stock"
fi
MEMGUARD_DIR='$HOME/.cache/dsv41-tensorfold'
log(){ echo "[$PROFILE] $*"; }
die(){ echo "[$PROFILE] ERROR: $*" >&2; exit 1; }

# ---------------------------------------------------------------- preflight
docker image inspect "$IMAGE" >/dev/null 2>&1 || die "image $IMAGE missing here (build: bash $KIT/scripts/prepare.sh, stops nothing else; needs a quiet host)"
$WORKER_SSH docker image inspect "$IMAGE" >/dev/null 2>&1 || die "image $IMAGE missing on the worker (prepare copies it)"
[[ -f "$HF_HEAD/hub/models--Mia-AiLab--DeepSeek-V4.1-Flash-1017-EXL3-EAQ-v1-2.9-bpw/snapshots/$MODEL_REV/model.safetensors.index.json" ]] \
  || die "checkpoint snapshot missing on head (pre-seed from x570:/mnt/LLM/hf-dl first)"
[[ -f "$HF_HEAD/hub/models--deepseek-ai--DeepSeek-V4.1-Flash-1017/snapshots/$ENGRAM_REV/model-00047-of-00048.safetensors" ]] \
  || die "Engram snapshot missing on head"
if [[ "$ABLIT" == 1 ]]; then
  [[ -f "$HF_HEAD/hub/models--drowzeys--keys-DeepSeek-V4.1-Flash-1017-Abliterated/snapshots/$ABLIT_REV/EXL3_MIA29_ABLIT_META.json" ]] \
    || die "overlay files missing on head (hf download with ABLIT_REVISION=$ABLIT_REV)"
fi
[[ -f "$HF_HEAD/$DATA_SUB/model/config.json" ]] || die "served folder missing on head ($DATA_SUB, prepare step 5)"
ls "$HF_HEAD/$DATA_SUB/rank-cache/"rank0of2-*.bin >/dev/null 2>&1 || die "rank 0 weight file missing on head ($DATA_SUB/rank-cache, prepare step 5)"
$WORKER_SSH "test -f $W_ENGRAM/model-00048-of-00048.safetensors" || die "Engram tables missing on worker ($W_ENGRAM, prepare step 7)"
$WORKER_SSH "ls $W_CACHE/rank1of2-*.bin >/dev/null 2>&1" || die "rank 1 weight file missing on worker ($W_CACHE, prepare step 7)"
# spill tier (compose/tf-rank.env): both ranks need their local spill folder; the engine
# refuses the start when a folder's filesystem has less free space than SPILL_MIN_FREE_GIB (50)
mkdir -p "$HOME/.cache/dsv41-tensorfold-spill"
$WORKER_SSH "mkdir -p /home/admin/.cache/dsv41-tensorfold-spill"
spill_head_gb=$(df --output=avail -BG "$HOME/.cache/dsv41-tensorfold-spill" | tail -1 | tr -dc 0-9)
spill_worker_gb=$($WORKER_SSH "df --output=avail -BG /home/admin/.cache/dsv41-tensorfold-spill | tail -1 | tr -dc 0-9" 2>/dev/null || echo 0)
(( spill_head_gb > 50 )) || die "spill: only ${spill_head_gb}G free on the head's spill fs, floor is 50G (engine would refuse)"
(( spill_worker_gb > 50 )) || die "spill: only ${spill_worker_gb}G free on the worker's spill fs, floor is 50G (engine would refuse; worker disk needs a cleanup)"
# the worker's NFS volume of the head's HF cache (read-only), created like prepare's ensure_nfs_volume
have=$($WORKER_SSH "docker volume inspect -f '{{index .Options \"device\"}} {{index .Options \"o\"}}' $NFS_VOLUME 2>/dev/null" || true)
if [[ -z "$have" ]]; then
  $WORKER_SSH "docker volume create --driver local --opt type=nfs --opt device=:/home/chriswang/.cache/huggingface \
    --opt o=addr=192.168.192.181,nfsvers=4.2,ro,nconnect=8,rsize=1048576,wsize=1048576,hard,timeo=600 $NFS_VOLUME" >/dev/null \
    || die "could not create the NFS volume $NFS_VOLUME on the worker (is the head's export live? exportfs -v)"
  log "created worker NFS volume $NFS_VOLUME (head HF cache, read-only)"
elif [[ "$have" != *":/home/chriswang/.cache/huggingface "* || "$have" != *"addr=192.168.192.181,"* ]]; then
  die "worker volume $NFS_VOLUME is '$have', not the head's HF cache export: docker volume rm $NFS_VOLUME there, or fix /etc/exports"
fi
if ss -ltn "sport = :$PORT" 2>/dev/null | grep -q LISTEN; then
  die "port $PORT already in use: $(ss -tlnp "sport = :$PORT" 2>/dev/null | tail -n +2)"
fi
# memory gate: weights 98.9 GiB/rank + engine reserve; counted as MemAvailable here (the recipe's
# memavail.sh also adds parked per-CPU pages; at activation on a quiet host this is close enough)
here_gb=$(awk '/^MemAvailable:/ {printf "%.0f", $2 / 1048576}' /proc/meminfo)
worker_gb=$($WORKER_SSH "awk '/^MemAvailable:/ {printf \"%.0f\", \$2 / 1048576}' /proc/meminfo" 2>/dev/null || echo 0)
(( here_gb >= MIN_AVAIL_GIB )) || die "only ${here_gb} GiB available here, $MIN_AVAIL_GIB needed (weights + reserve): stop other GPU work first (MIN_AVAIL_GIB=0 skips)"
(( worker_gb >= MIN_AVAIL_GIB )) || die "only ${worker_gb} GiB available on the worker, $MIN_AVAIL_GIB needed"
# serve flags against this build (upstream check; a typo would otherwise fail after rank 1 is up)
if [[ -f "$KIT/scripts/zig_flags.py" ]]; then
  docker run --rm --network none --entrypoint tensorfold-native "$IMAGE" capabilities --json |
    python3 "$KIT/scripts/zig_flags.py" serve /hf/x --backend cuda --host 0.0.0.0 --port $PORT --name "$SERVED" \
      --context "${TF_CONTEXT:-524288}" --parallel 4 --max-tokens 32768 --temperature 1.0 --top-p 0.95 --top-k 20 --thinking \
      >/dev/null 2>/tmp/ds41-flags.err || die "tensorfold-native rejects the serve flags: $(tail -2 /tmp/ds41-flags.err | tr '\n' ' ')"
fi
log "preflight OK (image both Sparks, snapshots, worker files, NFS volume, port $PORT free, mem ${here_gb}/${worker_gb} GiB)"

up_stack(){  # $1: extra compose override file ("" for none)
  local -a ov=(); [[ -n "${1:-}" ]] && ov=(-f "$DIR/$1")
  DOCKER_HOST=$WORKER_DH docker compose -p $PROJECT -f "$DIR/$WORKER_YML" "${ov[@]}" up -d || return 1
  $WORKER_SSH docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null | grep -q true || return 1
  docker compose -p $PROJECT -f "$DIR/$HEAD_YML" "${ov[@]}" up -d || return 1
}
gpu_gib(){
  local pids
  pids=$(docker top "$CONTAINER" -eo pid 2>/dev/null | tail -n +2 | paste -sd'|')
  [[ -n "$pids" ]] || { echo 0; return; }
  nvidia-smi --query-compute-apps=pid,used_memory --format=csv,noheader,nounits 2>/dev/null |
    awk -F', *' -v re="^($pids)$" '$1 ~ re { s += $2 } END { printf "%.1f", s / 1024 }'
}
down_stack(){ bash "$DIR/../compose-down.sh" >/dev/null 2>&1 || true; }

# ---------------------------------------------------------------- launch + readiness
log "compose up ($VARIANT variant; worker rank 1, then head rank 0; context ${TF_CONTEXT:-524288}, PARALLEL=4)"
up_stack "" || die "docker compose up failed"
t0=$SECONDS; next=30
while true; do
  if curl -sf --max-time 5 "$URL/v1/models" >/dev/null 2>&1; then result=ready; break; fi
  if ! docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null | grep -q true; then result=dead; break; fi
  if ! $WORKER_SSH docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null | grep -q true; then result=worker_dead; break; fi
  (( SECONDS - t0 >= WAIT_TIMEOUT )) && { result=timeout; break; }
  if (( SECONDS - t0 >= next )); then
    log "  … $((SECONDS - t0))s elapsed, $(gpu_gib) GiB on the GPU here (docker logs -f $CONTAINER; worker: $WORKER_SSH docker logs -f $CONTAINER)"
    next=$((next + 30))
  fi
  sleep 5
done
case "$result" in
  ready) ;;
  worker_dead) die "rank 1 exited before ready (worker: $WORKER_SSH docker logs $CONTAINER; head: docker logs --tail 15 $CONTAINER)" ;;
  dead) die "rank 0 exited before ready (code $(docker inspect -f '{{.State.ExitCode}}' "$CONTAINER" 2>/dev/null || echo '?')): $(docker logs --tail 15 "$CONTAINER" 2>&1 | tail -5 | tr '\n' ' ')" ;;
  timeout) log "not ready after ${WAIT_TIMEOUT}s -- ranks STILL RUNNING: docker logs -f $CONTAINER"; exit 1 ;;
esac
log "server answered after $((SECONDS - t0))s"

# ---------------------------------------------------------------- memguard (upstream memguard_start)
if [[ -x "$KIT/scripts/memguard.sh" ]]; then
  mkdir -p "$HOME/.cache/dsv41-tensorfold"
  bash "$KIT/scripts/memguard.sh" start "$CONTAINER" "${MEMGUARD_GIB:-2.5}" \
    "$HOME/.cache/dsv41-tensorfold/logs/memguard.log" "$HOME/.local/state/dsv41-tensorfold/memguard.pid" \
    "${MEMGUARD_HOLD_S:-4}" "${MEMGUARD_HARD_GIB:-1}" || log "WARN: memguard did not start here"
  $WORKER_SSH "mkdir -p $MEMGUARD_DIR/logs && cat > $MEMGUARD_DIR/memguard.sh && chmod +x $MEMGUARD_DIR/memguard.sh" \
    < "$KIT/scripts/memguard.sh" \
    && $WORKER_SSH "$MEMGUARD_DIR/memguard.sh start '$CONTAINER' ${MEMGUARD_GIB:-2.5} $MEMGUARD_DIR/logs/memguard.log $MEMGUARD_DIR/memguard.pid ${MEMGUARD_HOLD_S:-4} ${MEMGUARD_HARD_GIB:-1}" \
    || log "WARN: memguard did not start on the worker"
  log "memguard on: rank killed when available memory stays < ${MEMGUARD_GIB:-2.5} GiB for ${MEMGUARD_HOLD_S:-4}s (or < ${MEMGUARD_HARD_GIB:-1} GiB at once)"
fi

# ---------------------------------------------------------------- smoke test
if smoke=$(curl -s --max-time 300 "$URL/v1/chat/completions" -H 'Content-Type: application/json' \
             -d "{\"model\": \"$SERVED\", \"max_tokens\": 16, \"temperature\": 0, \"chat_template_kwargs\": {\"enable_thinking\": false}, \"messages\": [{\"role\": \"user\", \"content\": \"Reply with OK.\"}]}" |
           python3 -c 'import json,sys; r = json.load(sys.stdin); c = r["choices"][0]["message"].get("content") or ""; assert c.strip(); assert len(c.strip()) < 8 or len(set(c.strip())) > 2, "one repeated character"; print(repr(c.strip()[:40]) + ",", r["usage"]["completion_tokens"], "tokens")' 2>/dev/null); then
  log "smoke OK: $smoke"
else
  die "smoke test failed (no reply text / one repeated char); ranks still running on :$PORT"
fi
mem_here=$(awk '/^MemAvailable:/ {printf "%.1f", $2 / 1048576}' /proc/meminfo)
mem_there=$($WORKER_SSH "awk '/^MemAvailable:/ {printf \"%.1f\", \$2 / 1048576}' /proc/meminfo" 2>/dev/null || echo "?")
log "LIVE on :$PORT ($SERVED $VARIANT, image $IMAGE, context ${TF_CONTEXT:-524288}); mem after load: ${mem_here} GiB here / ${mem_there} GiB worker (memguard floor ${MEMGUARD_GIB:-2.5})"
