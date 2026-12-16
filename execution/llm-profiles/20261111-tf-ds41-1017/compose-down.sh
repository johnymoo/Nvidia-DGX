#!/usr/bin/env bash
# Stop the DS-V4.1-Flash-1017 stack on BOTH Sparks and remove its containers (docker compose
# down), saving each rank's log first; also stops memguard on both Sparks and resets any GPU
# clock pin this profile set (nvidia-smi -rgc). Safe when nothing runs (exit 0 unless the port
# stays busy). Old profiles' exclusion lists call this too:
#   bash ~/project/LLM/profiles/20261111-tf-ds41-1017/compose-down.sh
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/compose" && pwd)"
PROJECT=tf-ds41
CONTAINER=dsv41-1017-exl3-tf
WORKER_DH=ssh://admin@192.168.88.198
WORKER_SSH="ssh -o BatchMode=yes -o ConnectTimeout=10 admin@192.168.88.198"
PORT=8890
STOP_TIMEOUT="${STOP_TIMEOUT:-75}"   # spill tier (tf-rank.env) flushes pending writes on SIGTERM, TF_SPILL_FLUSH_MS=60s + margin
LOG_HEAD="$HOME/.cache/dsv41-tensorfold/logs"
LOG_WORKER='$HOME/.cache/dsv41-tensorfold/logs'
STATE_DIR="$HOME/.local/state/dsv41-tensorfold"
MEMGUARD_DIR='$HOME/.cache/dsv41-tensorfold'
log(){ echo "[profile:20261111-tf-ds41-1017] $*"; }

running(){ docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null | grep -q true; }
worker_running(){ $WORKER_SSH docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null | grep -q true; }
worker_up(){ $WORKER_SSH true 2>/dev/null; }

if running; then
  busy=$(curl -s --max-time 3 "http://127.0.0.1:$PORT/health" 2>/dev/null |
         python3 -c 'import json,sys; print(json.load(sys.stdin).get("requests_running", 0))' 2>/dev/null || echo 0)
  (( busy == 0 )) || log "WARN: $busy request(s) still running will be cut off"
fi

# memguard off first (it kills the container by design; stop it before we stop the ranks)
[[ -f "$STATE_DIR/memguard.pid" ]] && bash "$HOME/project/dsv41-1017-tf/scripts/memguard.sh" stop "$STATE_DIR/memguard.pid" 2>/dev/null
worker_up && $WORKER_SSH "[ -x $MEMGUARD_DIR/memguard.sh ] && $MEMGUARD_DIR/memguard.sh stop $MEMGUARD_DIR/memguard.pid; true" 2>/dev/null

# save rank logs before containers (and their json logs) go away
if docker inspect "$CONTAINER" >/dev/null 2>&1; then
  mkdir -p "$LOG_HEAD"; stamp=$(date +%Y%m%d-%H%M%S); f="$LOG_HEAD/$stamp-rank0.log.gz"
  docker logs --timestamps "$CONTAINER" 2>&1 | gzip > "$f" && log "rank 0 log: $f" || { rm -f "$f"; log "WARN: could not save rank 0 log"; }
  ls -1 "$LOG_HEAD"/*-rank0.log.gz 2>/dev/null | grep -vxF "$f" | LC_ALL=C sort -r | tail -n +11 | xargs -r rm -f
fi
if worker_up && $WORKER_SSH "docker inspect $CONTAINER >/dev/null 2>&1"; then
  stamp=$(date +%Y%m%d-%H%M%S)
  $WORKER_SSH "mkdir -p $HOME/.cache/dsv41-tensorfold/logs && f=$HOME/.cache/dsv41-tensorfold/logs/$stamp-rank1.log.gz; \
    docker logs --timestamps $CONTAINER 2>&1 | gzip > \$f && echo \"[profile:20261111-tf-ds41-1017] rank 1 log: \$f\"; \
    ls -1 $HOME/.cache/dsv41-tensorfold/logs/*-rank1.log.gz | grep -vxF \$f | LC_ALL=C sort -r | tail -n +11 | xargs -r rm -f" || log "WARN: could not save rank 1 log"
fi

docker compose -p $PROJECT -f "$DIR/compose.head.yml" down -t "$STOP_TIMEOUT" >/dev/null 2>&1 || true
DOCKER_HOST=$WORKER_DH docker compose -p $PROJECT -f "$DIR/compose.worker.yml" down -t "$STOP_TIMEOUT" >/dev/null 2>&1 || true
running        && docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
worker_running && $WORKER_SSH docker rm -f "$CONTAINER" >/dev/null 2>&1 || true

# undo this profile's clock pin (active-profile.sh pinned both GPUs to 2200; other stacks run unlocked)
sudo -n nvidia-smi -rgc >/dev/null 2>&1 && log "GPU clock pin reset here" || true
worker_up && $WORKER_SSH "sudo -n nvidia-smi -rgc >/dev/null 2>&1 && echo '[profile:20261111-tf-ds41-1017] GPU clock pin reset on worker' || true"

if ss -ltn "sport = :$PORT" 2>/dev/null | grep -q LISTEN; then
  log "WARN: port $PORT still listening after down"; exit 1
fi
log "DS41-1017 stack stopped and removed on both Sparks (port $PORT clear)"
