#!/usr/bin/env bash
# gb10-model-switch — free switching between DS production and GLM-5.3-Flash
# EXL3 on the gb10 pair. The two models cannot coexist on this GB10 2-node
# UMA setup, so every up/down is a whole-machine swap.
#
# Install on the head:  ~/bin/model-switch   (chmod +x)
# Usage:
#   model-switch ds    up | down | status
#   model-switch glm   up | down | status
#   model-switch swap            # stop whatever is up, start the other
#   model-switch status          # both stacks at a glance
#
# GLM config: ~/glm53-eval/GLM-5.3-Flash-EXL3-2x-DGX-Sparks/.env
# (recommended #219 config; see planning/02-working/2026-09-19-glm53-219-thindecode-results.md)
# DS config: /home/chriswang/dspark-vision/ official scripts (unchanged).
set -uo pipefail

GLM_REPO=/home/chriswang/glm53-eval/GLM-5.3-Flash-EXL3-2x-DGX-Sparks
DS_STOP=/home/chriswang/dspark-vision/stop-deepseek-v4-flash-dspark.sh
DS_START=/home/chriswang/dspark-vision/start-deepseek-v4-flash-dspark.sh
GLM_BASE=http://127.0.0.1:8890
DS_BASE=http://127.0.0.1:8890
DS_MODEL=deepseek-v4-flash-0731
GLM_MODEL=GLM-5.3-Flash-EXL3
GLM_UP_FLAGS=(SKIP_PULL=1 SKIP_DOWNLOAD=1 SKIP_SYNC=1 SKIP_BUILD=1)

log() { printf '[%s] %s\n' "$(date +%H:%M:%S)" "$*"; }
# Both models share client port 8890 now; tell them apart by served model id.
serving_model() { curl -fsS -m 3 "$DS_BASE/v1/models" 2>/dev/null | python3 -c 'import json,sys
try: print(json.load(sys.stdin)["data"][0]["id"])
except Exception: print("")' 2>/dev/null || echo ""; }
glm_ok() { [ "$(serving_model)" = "GLM-5.3-Flash-EXL3" ]; }
ds_ok() { [ "$(serving_model)" = "$DS_MODEL" ]; }
containers() { docker ps --format '{{.Names}}' | grep -E 'glm53|dspark' || true; }

wait_up() { # url name timeout_s
    local deadline=$((SECONDS + $3))
    while [ $SECONDS -lt $deadline ]; do
        curl -fsS -m 3 "$1/health" >/dev/null 2>&1 && { log "$2 healthy"; return 0; }
        sleep 10
    done
    log "FATAL: $2 not healthy within $3s"
    return 1
}

stop_glm() {
    glm_ok || ! docker ps --format '{{.Names}}' | grep -q glm53 || true
    if docker ps -a --format '{{.Names}}' | grep -q glm53; then
        log "stopping GLM"
        (cd "$GLM_REPO" && env "${GLM_UP_FLAGS[@]}" ./start.sh stop) >>/tmp/model-switch.log 2>&1
        sleep 2
    fi
    docker ps -a --format '{{.Names}}' | grep -q glm53 && \
        docker rm -f glm53-exl3-head glm53-exl3-worker >/dev/null 2>&1 || true
    ssh -o BatchMode=yes -o ConnectTimeout=5 admin@192.168.192.198 \
        "docker rm -f glm53-exl3-worker glm53-exl3-head" >/dev/null 2>&1 || true
    glm_ok && { log "GLM API still answering"; return 1; }
    log "GLM stopped"
}

stop_ds() {
    if ds_ok || docker ps --format '{{.Names}}' | grep -q dspark; then
        log "stopping DS (official script)"
        bash "$DS_STOP" >>/tmp/model-switch.log 2>&1 || { log "DS stop script failed"; return 1; }
    fi
    ds_ok && { log "DS still answering"; return 1; }
    log "DS stopped"
}

start_glm() {
    if glm_ok; then log "GLM already healthy"; return 0; fi
    log "starting GLM (~10 min boot)"
    (cd "$GLM_REPO" && env "${GLM_UP_FLAGS[@]}" ./start.sh) >>/tmp/model-switch.log 2>&1 \
        || { log "GLM start failed - see $GLM_REPO/logs/"; return 1; }
    wait_up "$GLM_BASE" "GLM" 60 || return 1
    log "GLM evidence: $(docker logs glm53-exl3-head 2>&1 | grep -ac 'dense fp8 groups') activation lines"
}

start_ds() {
    if ds_ok; then log "DS already healthy"; return 0; fi
    log "starting DS (~5-20 min boot)"
    bash "$DS_START" >>/tmp/model-switch.log 2>&1 || log "start script rc=$? - verifying by health"
    wait_up "$DS_BASE" "DS" 1500 || return 1
}

smoke() { # base model
    local out
    out=$(curl -fsS -m 60 "$1/v1/chat/completions" -H 'Content-Type: application/json' \
        -d "{\"model\":\"$2\",\"messages\":[{\"role\":\"user\",\"content\":\"1+1=?只回答数字\"}],\"max_tokens\":200,\"temperature\":0}" \
        | python3 -c 'import json,sys
m = json.load(sys.stdin)["choices"][0]["message"]
c = (m.get("content") or "") + (m.get("reasoning") or "") + (m.get("reasoning_content") or "")
print(c)' 2>/dev/null) || out=""
    case "$out" in *2*) log "smoke OK (1+1=2)"; return 0 ;; *) log "smoke got: ${out:-<empty>}"; return 1 ;; esac
}

cmd="${1:-status}"; action="${2:-}"
case "$cmd" in
  glm)
    case "$action" in
      up) stop_ds && start_glm && smoke "$GLM_BASE" "$GLM_MODEL" ;;
      down) stop_glm ;;
      status) glm_ok && echo "GLM: healthy" || echo "GLM: down"; containers | sed 's/^/  /' ;;
      *) echo "usage: model-switch glm {up|down|status}" >&2; exit 2 ;;
    esac ;;
  ds)
    case "$action" in
      up) stop_glm && start_ds && smoke "$DS_BASE" "$DS_MODEL" ;;
      down) stop_ds ;;
      status) ds_ok && echo "DS: healthy" || echo "DS: down"; containers | sed 's/^/  /' ;;
      *) echo "usage: model-switch ds {up|down|status}" >&2; exit 2 ;;
    esac ;;
  swap)
    if glm_ok; then log "swap: GLM -> DS"; stop_glm && start_ds && smoke "$DS_BASE" "$DS_MODEL"
    elif ds_ok; then log "swap: DS -> GLM"; stop_ds && start_glm && smoke "$GLM_BASE" "$GLM_MODEL"
    else log "neither stack is up; pick explicitly: model-switch glm up | ds up"; exit 1; fi ;;
  status)
    glm_ok && echo "GLM: healthy" || echo "GLM: down"
    ds_ok && echo "DS: healthy" || echo "DS: down"
    containers | sed 's/^/  /' ;;
  *) echo "usage: model-switch {glm|ds} {up|down|status} | swap | status" >&2; exit 2 ;;
esac
