#!/usr/bin/env bash
# GLM-5.3-Flash-EXL3 validation window orchestrator. Runs ON gb10 (head) under nohup.
# Sequence: idle-wait -> stop DS -> build image -> start GLM -> benchmarks ->
#           stop GLM -> restore DS -> verify -> summary.
# SAFETY: on every failure path (and on unexpected termination) DS is restored
# and verified; the ONLY acceptable terminal states are done / rolled_back /
# restore_failed (the last needs human eyes).
set -uo pipefail

EVAL_ROOT="$HOME/glm53-eval"
REPO="$EVAL_ROOT/GLM-5.3-Flash-EXL3-2x-DGX-Sparks"
BIN="$EVAL_ROOT/bin"
WORKER_SSH="admin@192.168.192.198"
DS_HOME="/home/chriswang/dspark-vision"
DS_STOP_SCRIPT="$DS_HOME/stop-deepseek-v4-flash-dspark.sh"
DS_START_SCRIPT="$DS_HOME/start-deepseek-v4-flash-dspark.sh"
DS_BASE="http://127.0.0.1:8890"
DS_MODEL="deepseek-v4-flash-0731"
GLM_PORT="18888"
GLM_BASE="http://127.0.0.1:${GLM_PORT}"
GLM_MODEL="GLM-5.3-Flash-EXL3"
LOCAL_TAG="glm53-flash-sm121:local"
FALLBACK_TAG="ghcr.io/miaai-lab/glm-5.3-flash-2x-dgx-sparks:exl3"
TS="$(date +%Y%m%dT%H%M%SZ)"
RES="$EVAL_ROOT/results/$TS"
STATE="$RES/state.txt"

mkdir -p "$RES" "$BIN"
exec > >(tee -a "$RES/window.log") 2>&1

log()  { printf '[window %s] %s\n' "$(date +%H:%M:%S)" "$*"; }
state(){ printf '%s\n' "$1" > "$STATE"; log "STATE=$1"; }
mem_mb(){ awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo; }
glm_health(){ curl -fsS -m 5 "$GLM_BASE/health" >/dev/null 2>&1; }
ds_health(){ curl -fsS -m 5 "$DS_BASE/health" >/dev/null 2>&1; }

wait_ds_healthy() {
    local deadline=$((SECONDS + ${1:-1200}))
    while [ $SECONDS -lt $deadline ]; do
        if ds_health; then log "DS healthy after wait"; return 0; fi
        sleep 10
    done
    return 1
}

restore_ds() {
    log "restoring DS via start-deepseek-v4-flash-dspark.sh (starts worker+head, waits for health)"
    bash "$DS_START_SCRIPT" >>"$RES/ds-restore.log" 2>&1 || log "start script rc=$? (its own wait may have timed out - verifying ourselves)"
    if wait_ds_healthy 1500; then
        curl -s -m 10 "$DS_BASE/v1/models" > "$RES/ds-models-after.json" 2>&1 || true
        local smoke
        smoke="$(curl -s -m 120 "$DS_BASE/v1/chat/completions" -H 'Content-Type: application/json' \
            -d "{\"model\":\"$DS_MODEL\",\"messages\":[{\"role\":\"user\",\"content\":\"1+1=? Reply with just the number.\"}],\"max_tokens\":16,\"chat_template_kwargs\":{\"thinking\":false}}" || true)"
        printf '%s\n' "$smoke" > "$RES/ds-smoke-after.json"
        if printf '%s' "$smoke" | grep -q '"2"'; then
            log "DS restored AND smoke OK (1+1=2)"
            return 0
        fi
        log "WARN DS healthy but smoke response unexpected (see ds-smoke-after.json)"
        return 0
    fi
    log "FATAL: DS did not become healthy within 20 min after restore"
    return 1
}

stop_glm() {
    log "stopping GLM containers"
    ( cd "$REPO" && ./start.sh stop ) >>"$RES/glm-stop.log" 2>&1 || true
    docker rm -f glm53-exl3-head >/dev/null 2>&1 || true
    ssh -o BatchMode=yes "$WORKER_SSH" "docker rm -f glm53-exl3-worker" >/dev/null 2>&1 || true
}

rollback() {
    state "rolling_back"
    stop_glm
    if restore_ds; then state "rolled_back"; else state "restore_failed"; fi
}

on_exit() {
    local rc=$?
    if ! grep -qE '^(done|rolled_back|restore_failed)$' "$STATE" 2>/dev/null; then
        log "unexpected exit (rc=$rc) with state=$(cat "$STATE" 2>/dev/null) -> emergency rollback"
        stop_glm
        if restore_ds; then state "rolled_back"; else state "restore_failed"; fi
    fi
}
trap on_exit EXIT
trap 'log "TERM received"; exit 130' TERM INT

# ----------------------------- phase 0: preflight ---------------------------
state "preflight"
[ -f "$EVAL_ROOT/prep-status/verify.ok" ] || { log "prep verify.ok missing"; rollback; exit 1; }
for f in bench_decode_18888.py bench_concurrent.py bench_prefill_ladder.py vision_glm_runner.py vision_compare.py; do
    [ -f "$BIN/$f" ] || { log "missing $BIN/$f - run setup first"; exit 1; }
done
[ -f "$EVAL_ROOT/assets/week36-menu.png" ] || { log "missing menu image"; exit 1; }
ds_health || { log "DS not healthy BEFORE window - aborting"; exit 1; }
curl -s -m 10 "$DS_BASE/v1/models" > "$RES/ds-models-before.json" || true
docker ps --format '{{.Names}}\t{{.Status}}' > "$RES/containers-before.txt"
printf 'mem_available_mb=%s\n' "$(mem_mb)" > "$RES/host-before.txt"
log "DS pre-window evidence captured"

# ----------------------------- phase 1: idle wait ---------------------------
state "ds_idle_wait"
idle_deadline=$((SECONDS + 1800))
tries=0
while :; do
    running="$(curl -s -m 5 "$DS_BASE/metrics" 2>/dev/null | awk '/^vllm:num_requests_running/{s+=$NF} END{print s+0}')"
    tries=$((tries + 1))
    if [ -n "$running" ] && [ "${running%.*}" = "0" ]; then
        log "DS idle (num_requests_running=0)"; break
    fi
    if [ -z "$running" ] && [ "$tries" -ge 6 ]; then
        log "no num_requests_running metric exposed - proceeding after ${tries} tries"
        break
    fi
    if [ $SECONDS -gt $idle_deadline ]; then
        log "idle wait timed out (running=${running:-unknown}) - proceeding (night window)"
        break
    fi
    sleep 15
done

# ----------------------------- phase 2: stop DS -----------------------------
state "ds_stopping"
log "stopping DS via stop-deepseek-v4-flash-dspark.sh (worker first, then head)"
if ! bash "$DS_STOP_SCRIPT" >>"$RES/ds-stop.log" 2>&1; then
    log "FATAL: DS stop script failed"
    rollback; exit 1
fi
stop_deadline=$((SECONDS + 240))
while ds_health; do
    if [ $SECONDS -gt $stop_deadline ]; then
        log "FATAL: DS still answering 240s after stop script"
        rollback; exit 1
    fi
    sleep 5
done
printf 'mem_available_mb_after_ds_stop=%s\n' "$(mem_mb)" > "$RES/host-after-ds-stop.txt"
log "DS stopped; MemAvailable=$(mem_mb)MB"

# ----------------------------- phase 3: build image -------------------------
state "building"
mkdir -p "$REPO/logs"
lib="$REPO/.glm53-lib.sh"
[ -f "$lib" ] || sed '$d' "$REPO/start.sh" > "$lib"
fallback_mode=0
build_ok=0
if IMAGE="$LOCAL_TAG" bash -c "
    source '$lib'
    want=\$(overlay_recipe_hash)
    have=\$(image_recipe_stamp)
    echo \"stamp_have=\$have want=\$want\"
    if docker image inspect '$LOCAL_TAG' >/dev/null 2>&1 && [ \"\$have\" = \"\$want\" ]; then
        echo ALREADY_BUILT; exit 0
    fi
    build_image" >>"$RES/build.log" 2>&1; then
    build_ok=1
    log "local E3 image ready"
else
    log "local build FAILED - trying GHCR fallback"
    if docker image inspect "$FALLBACK_TAG" >/dev/null 2>&1 || docker pull "$FALLBACK_TAG" >>"$RES/build.log" 2>&1; then
        sed -i "s|^EXL3_FAT_GROUPED=.*|EXL3_FAT_GROUPED=0|; s|^EXL3_FAT_KERNEL=.*|EXL3_FAT_KERNEL=0|; s|^IMAGE=.*|IMAGE=$FALLBACK_TAG|" "$REPO/.env"
        fallback_mode=1
        build_ok=1
        log "FALLBACK MODE: GHCR image, legacy fat path (prefill ~1K tok/s expected)"
    fi
fi
[ "$build_ok" = "1" ] || { log "no usable image - rollback"; rollback; exit 1; }
printf 'fallback_mode=%s\n' "$fallback_mode" > "$RES/mode.txt"

# ----------------------------- phase 4: start GLM ---------------------------
state "glm_booting"
boot_t0=$(date +%s)
if ! ( cd "$REPO" && SKIP_PULL=1 SKIP_DOWNLOAD=1 SKIP_SYNC=1 ./start.sh ) >"$RES/glm-start.out" 2>&1; then
    log "GLM start.sh failed"
    ( cd "$REPO" && ./start.sh stop ) >>"$RES/glm-stop.log" 2>&1 || true
    docker logs glm53-exl3-head >"$RES/glm-head-fail.log" 2>&1 || true
    ssh -o BatchMode=yes "$WORKER_SSH" "docker logs glm53-exl3-worker" >"$RES/glm-worker-fail.log" 2>&1 || true
    rollback; exit 1
fi
boot_secs=$(( $(date +%s) - boot_t0 ))
printf 'boot_secs=%s\n' "$boot_secs" > "$RES/boot.txt"
docker logs glm53-exl3-head 2>&1 | grep -a -iE "KV cache size|GPU KV cache|Maximum concurrency|max concurrency|pool" | tail -8 > "$RES/kv-pool.txt" || true
curl -s -m 10 "$GLM_BASE/v1/models" > "$RES/glm-models.json" || true
log "GLM healthy (boot ${boot_secs}s); KV pool line: $(tail -1 "$RES/kv-pool.txt" 2>/dev/null | head -c 200)"

# ----------------------------- phase 5: benchmarks --------------------------
state "benching"
BENCH_FAILED=0
run_bench() {
    local name="$1"; shift
    glm_health || { log "GLM unhealthy before $name - aborting benches"; BENCH_FAILED=1; return 1; }
    log "bench: $name"
    if "$@" >"$RES/$name.out" 2>&1; then
        log "bench OK: $name"
    else
        log "bench FAILED: $name (rc=$?, output in $name.out)"
    fi
    glm_health || { log "GLM unhealthy after $name - aborting benches"; BENCH_FAILED=1; return 1; }
    return 0
}

run_bench decode_structured_c1 python3 "$BIN/bench_decode_18888.py" --phase structured --structured --runs 5 --max-tokens 400 --skip-coherence --out "$RES/decode-structured.json"
[ "$BENCH_FAILED" = "0" ] || { rollback; exit 1; }
run_bench decode_prose_c1 python3 "$BIN/bench_decode_18888.py" --phase prose --runs 5 --max-tokens 400 --out "$RES/decode-prose.json"
[ "$BENCH_FAILED" = "0" ] || { rollback; exit 1; }
run_bench concurrent_structured_c2 python3 "$BIN/bench_concurrent.py" --out "$RES/conc-struct-c2.json" --prompt structured --concurrency 2 --runs 3
run_bench concurrent_structured_c4 python3 "$BIN/bench_concurrent.py" --out "$RES/conc-struct-c4.json" --prompt structured --concurrency 4 --runs 3
run_bench concurrent_prose_c2 python3 "$BIN/bench_concurrent.py" --out "$RES/conc-prose-c2.json" --prompt prose --concurrency 2 --runs 3
[ "$BENCH_FAILED" = "0" ] || { rollback; exit 1; }
run_bench prefill_ladder python3 "$BIN/bench_prefill_ladder.py" --out "$RES/prefill-ladder.json" --rungs 8,16,32,64,128,256 --repeats 2
[ "$BENCH_FAILED" = "0" ] || { rollback; exit 1; }
run_bench vision_suite python3 "$BIN/vision_glm_runner.py" --vision-compare "$BIN/vision_compare.py" --menu-image "$EVAL_ROOT/assets/week36-menu.png" --output "$RES/vision.json"
[ "$BENCH_FAILED" = "0" ] || { rollback; exit 1; }

{ free -g; echo ---; docker ps --format '{{.Names}}\t{{.Status}}'; } > "$RES/host-after-bench.txt"
docker logs glm53-exl3-head >"$RES/glm-head.log" 2>&1 || true
ssh -o BatchMode=yes "$WORKER_SSH" "docker logs glm53-exl3-worker" >"$RES/glm-worker.log" 2>&1 || true
log "all benches complete; evidence captured"

# ----------------------------- phase 6: stop GLM ----------------------------
state "glm_stopping"
stop_glm
glm_health && { log "WARN GLM API still up after stop"; }
log "GLM stopped"

# ----------------------------- phase 7: restore DS --------------------------
state "restoring_ds"
if restore_ds; then
    state "done"
    log "WINDOW COMPLETE - DS restored and verified"
else
    state "restore_failed"
    log "WINDOW ENDED IN RESTORE FAILURE - human attention required"
    exit 1
fi

# ----------------------------- phase 8: summary -----------------------------
python3 - "$RES" <<'PY'
import json, sys
from pathlib import Path
res = Path(sys.argv[1])
def load(name):
    p = res / name
    try:
        return json.loads(p.read_text())
    except Exception:
        return None
s = {"ts": res.name}
mode = res / "mode.txt"
if mode.exists():
    s["fallback_mode"] = "fallback_mode=1" in mode.read_text()
boot = res / "boot.txt"
if boot.exists():
    s["boot_secs"] = boot.read_text().strip()
kv = res / "kv-pool.txt"
if kv.exists():
    s["kv_pool_lines"] = kv.read_text().strip().splitlines()[-3:]
for name, key in (("decode-structured.json","decode_structured_c1"),
                  ("decode-prose.json","decode_prose_c1")):
    d = load(name)
    if d:
        s[key] = {"tok_s_median": d.get("tok_s_median"),
                  "accept_per_step_median": d.get("accepted_per_step_median"),
                  "accept_ratio_median": d.get("accept_ratio_median"),
                  "coherent": d.get("coherent")}
for name, key in (("conc-struct-c2.json","conc_structured_c2"),
                  ("conc-struct-c4.json","conc_structured_c4"),
                  ("conc-prose-c2.json","conc_prose_c2")):
    d = load(name)
    if d: s[key] = d.get("summary")
d = load("prefill-ladder.json")
if d:
    s["prefill_ladder"] = {k: v.get("prefill_tok_s_best") for k, v in (d.get("summary") or {}).items()}
    s["prefill_aborted"] = d.get("aborted", False)
    s["prefill_mem_min_mb"] = d.get("mem_min_overall_mb")
v = load("vision.json")
if v:
    glm = (v.get("treatments") or {}).get("off", {}).get("glm") or {}
    on_ = (v.get("treatments") or {}).get("on", {}).get("glm") or {}
    s["vision_off_quality"] = glm.get("quality")
    menu = glm.get("menu") or {}
    grade = menu.get("grade") or {}
    fallback = glm.get("menu_fallback") or {}
    s["menu_off"] = {"score": grade.get("passed"), "total": grade.get("total"),
                     "elapsed_s": menu.get("elapsed_s"),
                     "fallback_score": (fallback.get("grade") or {}).get("passed"),
                     "fallback_error": fallback.get("error")}
    g_on = (on_.get("menu") or {})
    s["menu_on"] = {"score": (g_on.get("grade") or {}).get("passed"),
                    "total": (g_on.get("grade") or {}).get("total"),
                    "elapsed_s": g_on.get("elapsed_s"),
                    "error": g_on.get("error")}
    perf = {}
    for mode_name, treat in (v.get("treatments") or {}).items():
        g = (treat or {}).get("glm", {}).get("performance") or {}
        for c, blob in g.items():
            perf[f"{mode_name}_{c}"] = blob.get("summary", {}).get("median_aggregate_tok_s")
    s["vision_perf_aggregate"] = perf
(res / "summary.json").write_text(json.dumps(s, indent=2, ensure_ascii=False))
print(json.dumps(s, indent=2, ensure_ascii=False))
PY
log "summary written to $RES/summary.json"
