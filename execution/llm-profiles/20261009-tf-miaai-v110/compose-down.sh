#!/usr/bin/env bash
# Stop the v110 stack on BOTH Sparks and remove its containers (docker compose down), saving each
# rank's log first (gzipped, newest LOG_KEEP kept) -- upstream stop.sh semantics, compose mechanics.
# Safe to run when nothing is running (exit 0). Old profiles' exclusion lists call this too:
#   bash ~/project/LLM/profiles/20261009-tf-miaai-v110/compose-down.sh
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/compose" && pwd)"
PROJECT=tf-mia110
IMAGE=tensorfold-glm53:v0.6.0-miav110
CONTAINER=glm53-flash-tf
WORKER_DH=ssh://admin@192.168.88.198
WORKER_SSH="ssh -o BatchMode=yes -o ConnectTimeout=10 admin@192.168.88.198"
PORT=8890
STOP_TIMEOUT="${STOP_TIMEOUT:-30}"
LOG_KEEP=10
LOG_HEAD="$HOME/.cache/tensorfold-glm53/logs"
LOG_WORKER=/home/admin/.cache/tensorfold-glm53/logs
log(){ echo "[profile:20261009-tf-miaai-v110] $*"; }

stamp=$(date +%Y%m%d-%H%M%S)
running(){ docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null | grep -q true; }
worker_running(){ $WORKER_SSH docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null | grep -q true; }

# warn about in-flight requests before cutting them off (upstream stop.sh behaviour)
if running; then
  busy=$(curl -s --max-time 3 "http://127.0.0.1:$PORT/health" 2>/dev/null |
         python3 -c 'import json,sys; print(json.load(sys.stdin).get("requests_running", 0))' 2>/dev/null || echo 0)
  (( busy == 0 )) || log "WARN: $busy request(s) still running will be cut off"
fi

# save rank logs before the containers (and their json logs) are removed
if docker inspect "$CONTAINER" >/dev/null 2>&1; then
  mkdir -p "$LOG_HEAD"
  f="$LOG_HEAD/$stamp-rank0.log.gz"
  docker logs --timestamps "$CONTAINER" 2>&1 | gzip > "$f" &&
    log "rank 0 log: $f" || { rm -f "$f"; log "WARN: could not save rank 0 log"; }
  ls -1 "$LOG_HEAD"/*-rank0.log.gz 2>/dev/null | grep -vxF "$f" | LC_ALL=C sort -r | tail -n +$((LOG_KEEP + 1)) | xargs -r rm -f
fi
$WORKER_SSH "docker inspect $CONTAINER >/dev/null 2>&1 && { mkdir -p $LOG_WORKER; f=$LOG_WORKER/$stamp-rank1.log.gz; \
  docker logs --timestamps $CONTAINER 2>&1 | gzip > \$f && echo \"[profile:20261009-tf-miaai-v110] rank 1 log: \$f\"; \
  ls -1 $LOG_WORKER/*-rank1.log.gz | grep -vxF \$f | LC_ALL=C sort -r | tail -n +$((LOG_KEEP + 1)) | xargs -r rm -f; }" || \
  log "WARN: could not save rank 1 log on the worker"

# stop + remove via compose (either node's compose file describes the same project), then by name
# as a belt-and-braces (the container name is the currency every profile's exclusion list uses)
docker compose -p $PROJECT -f "$DIR/compose.head.yml" down -t "$STOP_TIMEOUT" >/dev/null 2>&1 || true
DOCKER_HOST=$WORKER_DH docker compose -p $PROJECT -f "$DIR/compose.worker.yml" down -t "$STOP_TIMEOUT" >/dev/null 2>&1 || true
running            && docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
worker_running     && $WORKER_SSH docker rm -f "$CONTAINER" >/dev/null 2>&1 || true

if ss -ltn "sport = :$PORT" 2>/dev/null | grep -q LISTEN; then
  log "WARN: port $PORT still listening after down"; exit 1
fi
log "v110 stack stopped and removed on both Sparks (port $PORT clear)"
