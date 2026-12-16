#!/usr/bin/env bash
# Stop the DS-V4.1-Flash-1214 stack on BOTH Sparks (rank 0 + vision sidecar here, rank 1 on the worker), saving each
# rank's log first; stops memguard on both Sparks. Safe when nothing runs. Other profiles' exclusion lists call this:
#   bash ~/project/LLM/profiles/20261215-tf-ds41-1214/compose-down.sh
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/compose" && pwd)"
PROFILE=20261215-tf-ds41-1214
PROJECT=tf-ds41-1214
CONTAINER=dsv41-1214-exl3-tf
VISION=dsv41-vision
KIT="$HOME/project/dsv41-1214-tf"
WORKER_DH=ssh://admin@192.168.88.198
WORKER_SSH="ssh -o BatchMode=yes -o ConnectTimeout=10 admin@192.168.88.198"
PORT=8890
STOP_TIMEOUT="${STOP_TIMEOUT:-30}"     # upstream stop.sh default; TF_DRAIN_S=20 lets running replies finish
LOG_HEAD="$HOME/.cache/dsv41-tensorfold/logs"
STATE_DIR="$HOME/.local/state/dsv41-1214"
MEMGUARD_DIR='$HOME/.cache/dsv41-tensorfold'
log(){ echo "[$PROFILE] $*"; }
running(){ docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null | grep -q true; }
worker_up(){ $WORKER_SSH true 2>/dev/null; }

if running; then
  busy=$(curl -s --max-time 3 "http://127.0.0.1:$PORT/health" 2>/dev/null |
         python3 -c 'import json,sys; print(json.load(sys.stdin).get("requests_running", 0))' 2>/dev/null || echo 0)
  [[ "$busy" == 0 ]] || log "WARN: $busy request(s) still running will be cut off"
fi

# memguard first (it kills containers by design)
[[ -f "$STATE_DIR/memguard.pid" ]] && bash "$KIT/scripts/memguard.sh" stop "$STATE_DIR/memguard.pid" 2>/dev/null
worker_up && $WORKER_SSH "[ -x $MEMGUARD_DIR/memguard.sh ] && $MEMGUARD_DIR/memguard.sh stop $MEMGUARD_DIR/memguard-1214.pid; true" 2>/dev/null

stamp=$(date +%Y%m%d-%H%M%S)
if docker inspect "$CONTAINER" >/dev/null 2>&1; then
  mkdir -p "$LOG_HEAD"; f="$LOG_HEAD/$stamp-1214-rank0.log.gz"
  docker logs --timestamps "$CONTAINER" 2>&1 | gzip > "$f" && log "rank 0 log: $f" || { rm -f "$f"; log "WARN: could not save rank 0 log"; }
  ls -1 "$LOG_HEAD"/*-1214-rank0.log.gz 2>/dev/null | LC_ALL=C sort -r | tail -n +11 | xargs -r rm -f
fi
if worker_up && $WORKER_SSH "docker inspect $CONTAINER >/dev/null 2>&1"; then
  $WORKER_SSH "mkdir -p \$HOME/.cache/dsv41-tensorfold/logs && f=\$HOME/.cache/dsv41-tensorfold/logs/$stamp-1214-rank1.log.gz; \
    docker logs --timestamps $CONTAINER 2>&1 | gzip > \$f && echo \"[$PROFILE] rank 1 log: \$f\"; \
    ls -1 \$HOME/.cache/dsv41-tensorfold/logs/*-1214-rank1.log.gz | LC_ALL=C sort -r | tail -n +11 | xargs -r rm -f" || log "WARN: could not save rank 1 log"
fi

# stock and derisked share project/service/container names, so these files stop either variant
# rank 0 first (it is the API), then the follower, then the sidecar
docker compose -p $PROJECT -f "$DIR/compose.head.yml" stop -t "$STOP_TIMEOUT" rank >/dev/null 2>&1 || true
DOCKER_HOST=$WORKER_DH docker compose -p $PROJECT -f "$DIR/compose.worker.yml" down -t "$STOP_TIMEOUT" >/dev/null 2>&1 || true
docker compose -p $PROJECT -f "$DIR/compose.head.yml" down -t "$STOP_TIMEOUT" >/dev/null 2>&1 || true
docker rm -f "$CONTAINER" "$VISION" >/dev/null 2>&1 || true
worker_up && $WORKER_SSH "docker rm -f $CONTAINER $VISION >/dev/null 2>&1; true"   # VISION_ON_WORKER=1: sidecar lives on the worker

if ss -ltn "sport = :$PORT" 2>/dev/null | grep -q LISTEN; then
  log "WARN: port $PORT still listening after down"; exit 1
fi
log "DS41-1214 stack stopped and removed on both Sparks (port $PORT clear)"
