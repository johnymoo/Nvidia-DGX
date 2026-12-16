#!/usr/bin/env bash
# Launch the v110 stack with docker compose (replaces upstream start.sh, which is no longer used).
# Same semantics upstream start.sh provided for this setup:
#   - rank 1 (worker) first, then rank 0 (head, serves :8890)
#   - readiness wait on /v1/models (WAIT_TIMEOUT, default 1800s) with progress beats
#   - SPLIT=1 first-NCCL-connect retry (issue #36): once as-is, then with SPLIT=0 (compose-split0.yml)
#   - context refit: if the memory budget holds a smaller window, restart once with the named one
#   - smoke test before declaring success
# Idempotent-ish: refuses when :8890 is busy; compose recreates containers on each call.
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/compose" && pwd)"
PROFILE=20261009-tf-miaai-v110
PROJECT=tf-mia110
IMAGE=tensorfold-glm53:v0.6.0-miav110
CONTAINER=glm53-flash-tf
SERVED=GLM-5.3-Flash-EXL3
WORKER_DH=ssh://admin@192.168.88.198
WORKER_SSH="ssh -o BatchMode=yes -o ConnectTimeout=10 admin@192.168.88.198"
PORT=8890
URL=http://127.0.0.1:$PORT
WAIT_TIMEOUT="${WAIT_TIMEOUT:-1800}"
HF_HEAD="$HOME/.cache/huggingface"
HF_WORKER=/home/admin/.cache/huggingface
KC_BASE="$HOME/.cache/tensorfold-glm53"
KC_BASE_WORKER=/home/admin/.cache/tensorfold-glm53
MODEL_REV=57edefd2f5d9b371c8345883304d5af68b52fa24
DRAFTER_REV=7d74cdd881ed7e32c31175984a67823127b66cfe
log(){ echo "[$PROFILE] $*"; }
die(){ echo "[$PROFILE] ERROR: $*" >&2; exit 1; }

# ---------------------------------------------------------------- preflight
docker image inspect "$IMAGE" >/dev/null 2>&1 || die "image $IMAGE missing here (prepare: cd ~/project/glm53-miaai-tf-v110 && PULL=0 bash scripts/prepare.sh)"
$WORKER_SSH docker image inspect "$IMAGE" >/dev/null 2>&1 || die "image $IMAGE missing on the worker"
for spec in "models--Mia-AiLab--GLM-5.3-Flash-EXL3-4bpw-TensorFold-Ablit/snapshots/$MODEL_REV:$HF_HEAD:head" \
            "models--incoai--GLM-5.3-Flash-DFlash2/snapshots/$DRAFTER_REV:$HF_HEAD:head" \
            "models--Mia-AiLab--GLM-5.3-Flash-EXL3-4bpw-TensorFold-Ablit/snapshots/$MODEL_REV:$HF_WORKER:worker" \
            "models--incoai--GLM-5.3-Flash-DFlash2/snapshots/$DRAFTER_REV:$HF_WORKER:worker"; do
  sub=${spec%%:*}; rest=${spec#*:}; hf=${rest%%:*}; node=${rest##*:}
  if [[ "$node" == worker ]]; then   # the worker's cache is checked over ssh, not here
    $WORKER_SSH "[[ -f '$hf/hub/$sub/config.json' ]]" || die "snapshot $sub missing on $node ($hf)"
  else
    [[ -f "$hf/hub/$sub/config.json" ]] || die "snapshot $sub missing on $node ($hf)"
  fi
done
if ss -ltn "sport = :$PORT" 2>/dev/null | grep -q LISTEN; then
  die "port $PORT already in use: $(ss -tlnp "sport = :$PORT" 2>/dev/null | tail -n +2)"
fi
free_gb=$(free -g | awk '/^Mem:/ {print $7}')
(( free_gb >= 110 )) || log "WARN: only ${free_gb} GiB memory available (default window wants ~110); refit may kick in"

# kernel cache: per image patches-hash label, so another image's build never loads this one's
KCACHE=$(docker image inspect -f '{{index .Config.Labels "tf.patches"}}' "$IMAGE" 2>/dev/null || true)
[[ "$KCACHE" =~ ^[0-9a-f]{12}$ ]] || KCACHE=$(docker image inspect -f '{{.Id}}' "$IMAGE" | cut -d: -f2 | cut -c1-12)
mkdir -p "$KC_BASE/$KCACHE"
$WORKER_SSH "mkdir -p $KC_BASE_WORKER/$KCACHE"
log "image $IMAGE (patches $KCACHE); kernel cache dirs ready on both Sparks"

# tensorfold's own parser in a throwaway container: a typo fails before anything starts
docker run --rm --entrypoint python "$IMAGE" -c \
  'import sys; from tensorfold.cli import build_parser; build_parser().parse_args(sys.argv[1:])' \
  serve "/root/.cache/huggingface/hub/models--Mia-AiLab--GLM-5.3-Flash-EXL3-4bpw-TensorFold-Ablit/snapshots/$MODEL_REV" \
  --tp 2 --rank 0 --master 192.168.192.181 --master-port 29551 --name "$SERVED" --host 0.0.0.0 --port "$PORT" \
  --drafter "/root/.cache/huggingface/hub/models--incoai--GLM-5.3-Flash-DFlash2/snapshots/$DRAFTER_REV" \
  --context "${TF_CONTEXT:-1048576}" --parallel 8 --max-tokens 32768 --no-thinking --vision \
  >/dev/null 2>"$KC_BASE/args.err" || die "tensorfold rejects the arguments: $(tail -1 "$KC_BASE/args.err")"

up_stack(){  # $1: extra compose override file ("" for none)
  local -a ov=(); [[ -n "${1:-}" ]] && ov=(-f "$DIR/$1")
  KERNEL_DIR="$KC_BASE_WORKER/$KCACHE" DOCKER_HOST=$WORKER_DH \
    docker compose -p $PROJECT -f "$DIR/compose.worker.yml" "${ov[@]}" up -d || return 1
  $WORKER_SSH docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null | grep -q true || return 1
  KERNEL_DIR="$KC_BASE/$KCACHE" \
    docker compose -p $PROJECT -f "$DIR/compose.head.yml" "${ov[@]}" up -d || return 1
}
gpu_gib(){
  local pids
  pids=$(docker top "$CONTAINER" -eo pid 2>/dev/null | tail -n +2 | paste -sd'|')
  [[ -n "$pids" ]] || { echo 0; return; }
  nvidia-smi --query-compute-apps=pid,used_memory --format=csv,noheader,nounits 2>/dev/null |
    awk -F', *' -v re="^($pids)$" '$1 ~ re { s += $2 } END { printf "%.1f", s / 1024 }'
}
down_stack(){ bash "$DIR/../compose-down.sh" >/dev/null 2>&1 || true; }

# ---------------------------------------------------------------- launch + readiness (+ retries)
split_tries=0; refitted=0
start=$SECONDS
for attempt in 1 2 3 4; do
  ov=""; (( split_tries >= 2 )) && ov="compose-split0.yml"
  what="SPLIT=1"; (( split_tries >= 2 )) && what="SPLIT=0"
  log "attempt $attempt: compose up (worker rank 1, then head rank 0; $what; context ${TF_CONTEXT:-1048576})"
  up_stack "$ov" || die "docker compose up failed"
  result=""; refit=""; t0=$SECONDS; next=15
  while true; do
    if curl -sf --max-time 5 "$URL/v1/models" >/dev/null 2>&1; then result=ready; break; fi
    if ! docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null | grep -q true; then
      # (grep without -q: an early exit fails the pipe under pipefail, as upstream stop.sh notes)
      if { docker logs "$CONTAINER" 2>&1; $WORKER_SSH docker logs "$CONTAINER" 2>&1; } |
         grep 'NCCL error 2: unhandled system error' >/dev/null && (( split_tries < 2 )); then result=split; break; fi
      refit=$(docker logs "$CONTAINER" 2>&1 | sed -n 's/.*largest fitting prompt-plus-reply window: \([0-9]*\) tokens.*/\1/p' | tail -1)
      [[ -n "$refit" && $refitted == 0 ]] && { result=refit; break; }
      result=dead; break
    fi
    if ! $WORKER_SSH docker inspect -f '{{.State.Running}}' "$CONTAINER" 2>/dev/null | grep -q true; then
      if { docker logs "$CONTAINER" 2>&1; $WORKER_SSH docker logs "$CONTAINER" 2>&1; } |
         grep 'NCCL error 2: unhandled system error' >/dev/null && (( split_tries < 2 )); then result=split; break; fi
      result=worker_dead; break
    fi
    (( SECONDS - t0 >= WAIT_TIMEOUT )) && { result=timeout; break; }
    if (( SECONDS - t0 >= next )); then
      log "  … $((SECONDS - t0))s elapsed, $(gpu_gib) GiB on the GPU here (full log: docker logs -f $CONTAINER)"
      next=$((next + 15))
    fi
    sleep 3
  done
  case "$result" in
    ready) break ;;
    split)
      split_tries=$((split_tries + 1)); down_stack
      if (( split_tries == 1 )); then log "a rank's first NCCL connection failed with SPLIT=1 (issue #36): starting again as it was"
      else log "it failed again: starting with SPLIT=0 (prompt chunks unsplit; same replies)"; fi
      continue ;;
    refit)
      oldctx=${TF_CONTEXT:-1048576}
      refitted=1; export TF_CONTEXT=$refit; down_stack
      log "memory budget holds a ${refit}-token window, not $oldctx: restarting with --context $refit"
      continue ;;
    worker_dead)
      die "rank 1 on the worker exited before ready ($(docker logs --tail 10 "$CONTAINER" 2>&1 | tail -3 | tr '\n' ' '); worker: $WORKER_SSH docker logs $CONTAINER)" ;;
    dead)
      die "rank 0 exited before ready (code $(docker inspect -f '{{.State.ExitCode}}' "$CONTAINER" 2>/dev/null || echo '?')): $(docker logs --tail 10 "$CONTAINER" 2>&1 | tail -3 | tr '\n' ' ')" ;;
    timeout)
      log "not ready after ${WAIT_TIMEOUT}s -- the ranks are STILL RUNNING: docker logs -f $CONTAINER / $WORKER_SSH docker logs -f $CONTAINER"
      exit 1 ;;
  esac
done
log "server answered after $((SECONDS - start))s"

# ---------------------------------------------------------------- smoke test
SERVED_NOW=$(curl -s --max-time 5 "$URL/v1/models" 2>/dev/null |
             python3 -c 'import json,sys; print(json.load(sys.stdin)["data"][0]["id"])' 2>/dev/null || echo "$SERVED")
if smoke=$(curl -s --max-time 180 "$URL/v1/chat/completions" -H 'Content-Type: application/json' \
             -d "{\"model\": \"$SERVED_NOW\", \"max_tokens\": 32, \"temperature\": 0, \"chat_template_kwargs\": {\"enable_thinking\": false}, \"messages\": [{\"role\": \"user\", \"content\": \"Reply with OK.\"}]}" |
           python3 -c 'import json,sys; r = json.load(sys.stdin); c = r["choices"][0]["message"].get("content") or ""; assert c.strip(); print(repr(c.strip()[:40]) + ",", r["usage"]["completion_tokens"], "tokens")' 2>/dev/null); then
  log "smoke OK: $smoke"
else
  die "the smoke test failed (no reply text); the ranks are still running on :$PORT"
fi
log "LIVE on :$PORT (model: $SERVED_NOW, image $IMAGE patches $KCACHE, context ${TF_CONTEXT:-1048576}, PARALLEL=8)"
