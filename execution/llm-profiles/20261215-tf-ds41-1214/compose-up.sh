#!/usr/bin/env bash
# Launch the DS-V4.1-Flash-1214 stack with docker compose (replaces upstream start.sh step 3-5).
# Order as upstream: vision sidecar (worker, VISION_ON_WORKER=1) -> rank 1 (worker) -> rank 0 (serves :8890); readiness wait; smoke test;
# memguard on both Sparks. Assumes scripts/prepare.sh has completed (active-profile.sh runs it first).
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/compose" && pwd)"
KIT="$HOME/project/dsv41-1214-tf"
PROFILE=20261215-tf-ds41-1214
PROJECT=tf-ds41-1214
IMAGE=tensorfold-dsv41:dsv41-mul1-tp2-132e8c093f4e
CONTAINER=dsv41-1214-exl3-tf
VISION=dsv41-vision
SERVED=DeepSeek-V4.1-Flash-1214
VARIANT="${VARIANT:-stock}"                         # stock | derisked (same image, Engram and engine env; only the checkpoint differs)
case "$VARIANT" in
  stock)    M=DeepSeek-V4.1-Flash-1214-EXL3-v3-2.9bpw;          HEAD_YML=compose.head.yml;          WORKER_YML=compose.worker.yml ;;
  derisked) M=DeepSeek-V4.1-Flash-1214-DERISKED-EXL3-v3-2.9bpw; HEAD_YML=compose.head.derisked.yml; WORKER_YML=compose.worker.derisked.yml ;;
  *) echo "VARIANT must be stock or derisked" >&2; exit 1 ;;
esac
WORKER_DH=ssh://admin@192.168.88.198
WORKER_SSH="ssh -o BatchMode=yes -o ConnectTimeout=10 admin@192.168.88.198"
WORKER_SCP_HOST=admin@192.168.88.198
PORT=8890
URL=http://127.0.0.1:$PORT
WAIT_TIMEOUT="${WAIT_TIMEOUT:-2400}"
MIN_AVAIL_GIB="${MIN_AVAIL_GIB:-110}"          # recipe default (config.sh)
STATE_DIR="$HOME/.local/state/dsv41-1214"
C="$HOME/.cache/dsv41-tensorfold"
W_C=/home/admin/.cache/dsv41-tensorfold
MEMGUARD_DIR='$HOME/.cache/dsv41-tensorfold'
log(){ echo "[$PROFILE] $*"; }
die(){ echo "[$PROFILE] ERROR: $*" >&2; exit 1; }

# ---------------------------------------------------------------- preflight
docker image inspect "$IMAGE" >/dev/null 2>&1 || die "image $IMAGE missing here (run active-profile.sh, which runs $KIT/scripts/prepare.sh)"
$WORKER_SSH docker image inspect "$IMAGE" >/dev/null 2>&1 || die "image $IMAGE missing on the worker (prepare copies it)"
[[ -s "$HOME/models/hf/$M/model.safetensors.index.json" ]] || die "checkpoint missing on head ($HOME/models/hf/$M; transfer-from-x570.sh)"
$WORKER_SSH "test -s /home/admin/models/hf/$M/model.safetensors.index.json" || die "checkpoint missing on worker (prepare step 3)"
[[ -s "$C/engram-1589ebaa-r0/engram-l1-r0of2.bin" && -s "$C/engram-1589ebaa-r0/engram-l14-r0of2.bin" ]] || die "packed rank 0 Engram missing (prepare step 4)"
$WORKER_SSH "test -s $W_C/engram-1589ebaa-r1/engram-l1-r1of2.bin && test -s $W_C/engram-1589ebaa-r1/engram-l14-r1of2.bin" || die "packed rank 1 Engram missing on worker (prepare step 4)"
[[ -d "$C/assets-$M-ctx524288" ]] || die "runtime assets missing (prepare step 5)"
$WORKER_SSH "test -d $W_C/assets-$M-ctx524288" || die "runtime assets missing on worker (prepare step 5)"
[[ -s "$KIT/scripts/seccomp-io-uring.json" ]] || die "seccomp profile missing ($KIT/scripts/seccomp-io-uring.json)"
grep -q "^TF_DSV41_CONTEXT=524288$" "$DIR/tf-engine.env" || die "tf-engine.env does not match this profile (regenerate: bash ../gen-engine-env.sh)"
if ss -ltn "sport = :$PORT" 2>/dev/null | grep -q LISTEN; then die "port $PORT already in use: $(ss -tlnp "sport = :$PORT" 2>/dev/null | tail -n +2)"; fi
if $WORKER_SSH "ss -ltn 'sport = :18950' | grep -q LISTEN"; then die "vision port 18950 already in use on the worker"; fi
here_gb=$(awk '/^MemAvailable:/ {printf "%.0f", $2 / 1048576}' /proc/meminfo)
worker_gb=$($WORKER_SSH "awk '/^MemAvailable:/ {printf \"%.0f\", \$2 / 1048576}' /proc/meminfo" 2>/dev/null || echo 0)
(( here_gb >= MIN_AVAIL_GIB )) || die "only ${here_gb} GiB available here, $MIN_AVAIL_GIB needed: stop other GPU work first (MIN_AVAIL_GIB=0 skips)"
(( worker_gb >= MIN_AVAIL_GIB )) || die "only ${worker_gb} GiB available on the worker, $MIN_AVAIL_GIB needed"
log "preflight OK ($VARIANT variant; image, checkpoint, packed Engram, assets on both Sparks; port $PORT free; mem ${here_gb}/${worker_gb} GiB)"

# ---------------------------------------------------------------- per-start files (as upstream start.sh)
mkdir -p "$STATE_DIR" "$C/prepared-$M" "$C/sessions-$M" "$C/cache-$M" "$C/logs"
$WORKER_SSH "mkdir -p $W_C/prepared-$M $W_C/sessions-$M $W_C/cache-$M \$HOME/.local/state/dsv41-tensorfold && chmod 700 \$HOME/.local/state/dsv41-tensorfold"
if [[ ! -s "$STATE_DIR/rank-secret" ]]; then ( umask 077; head -c 32 /dev/urandom | base64 > "$STATE_DIR/rank-secret" ); fi
chmod 600 "$STATE_DIR/rank-secret"
scp -q "$STATE_DIR/rank-secret" "$WORKER_SCP_HOST:.local/state/dsv41-tensorfold/rank-secret" && $WORKER_SSH "chmod 600 .local/state/dsv41-tensorfold/rank-secret" \
  || die "could not copy the rank secret to the worker"

down_all(){ bash "$DIR/../compose-down.sh" >/dev/null 2>&1 || true; }

# ---------------------------------------------------------------- compact memory (upstream README tip; best effort)
# Defragment free pages before the large pinned allocations; harmless if sudo is unavailable.
sudo -n sh -c "sync; echo 1 > /proc/sys/vm/compact_memory" 2>/dev/null && log "compact_memory: head done" || log "compact_memory: head skipped (no sudo -n)"
$WORKER_SSH 'sudo -n sh -c "sync; echo 1 > /proc/sys/vm/compact_memory"' 2>/dev/null && log "compact_memory: worker done" || log "compact_memory: worker skipped (no sudo -n)"

# ---------------------------------------------------------------- launch
# vision sidecar on the worker (VISION_ON_WORKER=1 since 2026-12-16 23:xx: head memory headroom), as upstream start.sh:
# sync the head's tools/vision (carries the PR #206 LRU patch) to the worker, start it, wait for the CX7 port
log "vision sidecar $VISION on the worker (192.168.192.198:18950)"
$WORKER_SSH "docker rm -f $VISION >/dev/null 2>&1; mkdir -p $W_C/vision" || { down_all; die "worker unreachable"; }
tar -C "$KIT/tools/vision" -cf - . | $WORKER_SSH "tar -C $W_C/vision -xf -" || { down_all; die "could not sync tools/vision to the worker"; }
DOCKER_HOST=$WORKER_DH docker compose -p $PROJECT -f "$DIR/$WORKER_YML" up -d vision >/dev/null || { down_all; die "vision sidecar: compose up failed on the worker"; }
for _ in $(seq 1 300); do $WORKER_SSH "ss -ltn 'sport = :18950' | grep -q LISTEN" && break; sleep 1; done
$WORKER_SSH "ss -ltn 'sport = :18950' | grep -q LISTEN" || { down_all; die "vision sidecar did not listen on the worker :18950 (ssh worker docker logs $VISION)"; }

log "rank 1 on the worker, then rank 0 here (context 524288, pool 1572864, PARALLEL=4, session slots on)"
DOCKER_HOST=$WORKER_DH docker compose -p $PROJECT -f "$DIR/$WORKER_YML" up -d rank >/dev/null || { down_all; die "worker compose up failed"; }
$WORKER_SSH docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null | grep -q true || { down_all; die "rank 1 did not start"; }
docker compose -p $PROJECT -f "$DIR/$HEAD_YML" up -d rank >/dev/null || { down_all; die "head compose up failed"; }

t0=$SECONDS; next=30
while true; do
  if curl -sf --max-time 5 "$URL/v1/models" >/dev/null 2>&1; then result=ready; break; fi
  docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null | grep -q true || { result=dead; break; }
  $WORKER_SSH docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null | grep -q true || { result=worker_dead; break; }
  (( SECONDS - t0 >= WAIT_TIMEOUT )) && { result=timeout; break; }
  (( SECONDS - t0 >= next )) && { log "  … $((SECONDS - t0))s, $(awk '/^MemAvailable:/ {printf "%.1f", $2/1048576}' /proc/meminfo) GiB available here (docker logs -f $CONTAINER)"; next=$((next + 30)); }
  sleep 5
done
case "$result" in
  ready) ;;
  worker_dead) die "rank 1 exited before ready ($WORKER_SSH docker logs --tail 30 $CONTAINER); ranks left for inspection, compose-down.sh cleans up" ;;
  dead) die "rank 0 exited before ready: $(docker logs --tail 15 "$CONTAINER" 2>&1 | tail -5 | tr '\n' ' ')" ;;
  timeout) log "not ready after ${WAIT_TIMEOUT}s -- ranks STILL RUNNING: docker logs -f $CONTAINER"; exit 1 ;;
esac
log "server answered after $((SECONDS - t0))s"

# ---------------------------------------------------------------- memguard (upstream memguard_start, recipe defaults)
bash "$KIT/scripts/memguard.sh" start "$CONTAINER" "${MEMGUARD_GIB:-2.0}" "$C/logs/memguard-1214.log" "$STATE_DIR/memguard.pid" \
  "${MEMGUARD_HOLD_S:-4}" "${MEMGUARD_HARD_GIB:-1}" || log "WARN: memguard did not start here"
$WORKER_SSH "mkdir -p $MEMGUARD_DIR/logs && cat > $MEMGUARD_DIR/memguard.sh && chmod +x $MEMGUARD_DIR/memguard.sh" < "$KIT/scripts/memguard.sh" \
  && $WORKER_SSH "$MEMGUARD_DIR/memguard.sh start '$CONTAINER' ${MEMGUARD_GIB:-2.0} $MEMGUARD_DIR/logs/memguard-1214.log $MEMGUARD_DIR/memguard-1214.pid ${MEMGUARD_HOLD_S:-4} ${MEMGUARD_HARD_GIB:-1}" \
  || log "WARN: memguard did not start on the worker"

# ---------------------------------------------------------------- smoke test (upstream step 5)
if smoke=$(curl -s --max-time 300 "$URL/v1/chat/completions" -H 'Content-Type: application/json' \
             -d "{\"model\": \"$SERVED\", \"max_tokens\": 16, \"temperature\": 0, \"chat_template_kwargs\": {\"enable_thinking\": false}, \"messages\": [{\"role\": \"user\", \"content\": \"What is 17 * 23? Reply with the number only.\"}]}" |
           python3 -c 'import json,sys; r = json.load(sys.stdin); c = r["choices"][0]["message"].get("content") or ""; assert c.strip(); print(repr(c.strip()[:40]) + ",", r["usage"]["completion_tokens"], "tokens")' 2>/dev/null); then
  log "smoke OK: $smoke"
else
  die "smoke test failed; ranks still running on :$PORT"
fi
mem_here=$(awk '/^MemAvailable:/ {printf "%.1f", $2 / 1048576}' /proc/meminfo)
mem_there=$($WORKER_SSH "awk '/^MemAvailable:/ {printf \"%.1f\", \$2 / 1048576}' /proc/meminfo" 2>/dev/null || echo "?")
log "LIVE on :$PORT ($SERVED $VARIANT, image $IMAGE); mem after load: ${mem_here} GiB here / ${mem_there} GiB worker (memguard floor ${MEMGUARD_GIB:-2.0})"
