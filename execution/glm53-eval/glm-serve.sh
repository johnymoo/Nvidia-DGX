#!/usr/bin/env bash
# One-command GLM-5.3-Flash-EXL3 serve control from the workspace Mac.
# Wraps the upstream launcher (head start.sh / stop.sh, which own the
# glm53-exl3-{head,worker} containers) and the DS production swap, because
# GLM and DS cannot coexist on this GB10 pair.
#
# Usage:
#   glm-serve.sh up       stop DS -> start GLM (recommended .env config),
#                         wait healthy, print activation evidence
#   glm-serve.sh down     stop GLM -> start DS via official script, wait healthy
#   glm-serve.sh status   both stacks' container/health state
#
# The recommended config lives in head:~/glm53-eval/GLM-5.3-Flash-EXL3-2x-DGX-Sparks/.env
# (#219 image + LOAD_FORMAT= empty + adaptive-k + dense-FP8 + MOE_FAST=1; see
# planning/02-working/2026-09-19-glm53-219-thindecode-results.md).
# Boot ~10 min; weights/caches stay on disk so later starts are faster than cold.
# Bench suite + retry policy: use window-step.sh up/restore instead.
set -euo pipefail

HEAD=${HEAD:-gb10}
REPO=/home/chriswang/glm53-eval/GLM-5.3-Flash-EXL3-2x-DGX-Sparks
DS_STOP=/home/chriswang/dspark-vision/stop-deepseek-v4-flash-dspark.sh
DS_START=/home/chriswang/dspark-vision/start-deepseek-v4-flash-dspark.sh

h() { ssh "$HEAD" "$*"; }
# Both models share client port 8890; distinguish by served model id.
glm_ok() { h "curl -fsS -m 3 http://127.0.0.1:8890/v1/models" 2>/dev/null | grep -q GLM-5.3-Flash-EXL3; }
ds_ok() { h "curl -fsS -m 3 http://127.0.0.1:8890/v1/models" 2>/dev/null | grep -q deepseek-v4-flash-0731; }

case "${1:-status}" in
  up)
    if glm_ok; then echo "GLM already healthy on :8890 - nothing to do"; exit 0; fi
    echo ">> stopping DS (GLM needs the whole machine)"
    h "bash $DS_STOP" | tail -1
    echo ">> starting GLM (launcher waits for health itself, ~10 min)"
    h "cd $REPO && SKIP_PULL=1 SKIP_DOWNLOAD=1 SKIP_SYNC=1 SKIP_BUILD=1 ./start.sh" | tail -3
    glm_ok && echo ">> GLM healthy" || { echo ">> GLM NOT healthy - check $REPO/logs/"; exit 1; }
    echo ">> activation evidence:"
    h "docker logs glm53-exl3-head 2>&1 | grep -aE 'dense fp8 groups|query lens' | head -2"
    ;;
  down)
    echo ">> stopping GLM"
    h "cd $REPO && SKIP_PULL=1 SKIP_DOWNLOAD=1 SKIP_SYNC=1 SKIP_BUILD=1 ./start.sh stop" | tail -1
    glm_ok && { echo "GLM still answering"; exit 1; }
    echo ">> starting DS"
    h "bash $DS_START" | tail -1
    for i in $(seq 1 120); do ds_ok && break; sleep 10; done
    ds_ok && echo ">> DS healthy" || { echo ">> DS NOT healthy yet - check head dspark logs"; exit 1; }
    ;;
  status)
    echo "-- head containers --"; h "docker ps -a --format '{{.Names}}\t{{.Status}}' | grep -E 'glm53|dspark' || echo none"
    echo "-- GLM :8890 --"; glm_ok && echo healthy || echo down
    echo "-- DS :8890 --"; ds_ok && echo healthy || echo down
    echo "-- GLM model --"; h "curl -fsS -m 3 http://127.0.0.1:8890/v1/models 2>/dev/null | head -c 120 || echo n/a"
    echo
    ;;
  *)
    echo "Usage: $0 {up|down|status}" >&2
    exit 2
    ;;
esac
