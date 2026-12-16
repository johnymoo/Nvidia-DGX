#!/usr/bin/env bash
# EXL3 retention window — decisive gates (run on gb10 AFTER the profile is healthy).
# Gate 1 (THE decision): agent ladder, 2 agents — no sibling cliff
#         (post-admit TTFT p50 <= 3s; dense-policy reference was 155-160s/step,
#          B12X reference 1.84s).
# Gate 2: DFlash2 acceptance healthy (count-200 accept/step >= 5.5; history 6.6-6.9).
# Gate 3: boot sanity — KV size line logged, retention resolved-vector line, no OOM/Traceback.
# Usage: bash run-gates.sh [BASE_URL]   (default http://127.0.0.1:18888)
set -uo pipefail
BASE=${1:-http://127.0.0.1:18888}
DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
R=$DIR/results; mkdir -p "$R"
KIT=$HOME/glm53-exl3-kit263
LOG=/tmp/exl3-serve.log
BENCH=$HOME/glm53-nvfp4-eval/bench
PASS=0; FAIL=0
say(){ echo "== $*"; }

say "Gate 3: boot sanity"
grep -E "GPU KV cache size" "$LOG" | tail -1 | tee "$R/kv-line.txt" || true
grep -iE "retention|resolved.*vector|hybrid APC groups" "$LOG" | tail -4 | tee "$R/retention-line.txt" || true
ERRS=$(grep -icE "Traceback|out of memory|retry counter exceeded" "$LOG")
[ "$ERRS" -eq 0 ] && { say "  PASS: no boot errors"; PASS=$((PASS+1)); } || { say "  FAIL: $ERRS error lines"; FAIL=$((FAIL+1)); }

MODEL=$(curl -s -m 5 "$BASE/v1/models" | python3 -c "import json,sys; print(json.load(sys.stdin)['data'][0]['id'])" 2>/dev/null)
say "model=$MODEL base=$BASE"
curl -s -m 5 -o /dev/null -w "health:%{http_code}\n" "$BASE/health" || true
# bench_decode.py takes BENCH_BASE env (no --base flag); bench_concurrent takes --base/--model;
# bench_agent_context.py takes --endpoint.
export BENCH_BASE="$BASE"

say "Gate 2: count-200 acceptance"
python3 "$BENCH/bench_decode.py" --phase count-1-200 --structured --runs 3 --max-tokens 200 \
  --out "$R/g-count200.json" 2>&1 | tail -1
A=$(python3 -c "import json;print(json.load(open('$R/g-count200.json'))['accepted_per_step_median'])")
python3 -c "import sys;sys.exit(0 if float('$A')>=5.5 else 1)" && { say "  PASS: accept/step $A >= 5.5"; PASS=$((PASS+1)); } || { say "  FAIL: accept/step $A < 5.5"; FAIL=$((FAIL+1)); }

say "Standard suite (reference: B' history — prose 34.2 / struct 77.5 / cc2 126 / cc4 180)"
python3 "$BENCH/bench_decode.py" --phase prose-c1 --runs 3 --max-tokens 400 --out "$R/g-prose.json" 2>&1 | tail -1
python3 "$BENCH/bench_concurrent.py" --base "$BASE" --model "$MODEL" --prompt structured --concurrency 2 --runs 3 --out "$R/g-cc2.json" 2>&1 | tail -1
python3 "$BENCH/bench_concurrent.py" --base "$BASE" --model "$MODEL" --prompt structured --concurrency 4 --runs 3 --out "$R/g-cc4.json" 2>&1 | tail -1
python3 "$BENCH/bench_concurrent.py" --base "$BASE" --model "$MODEL" --prompt prose --concurrency 4 --runs 3 --thinking-kwargs '{"enable_thinking": true}' --out "$R/g-cc4think.json" 2>&1 | tail -1

say "Gate 1: agent ladder (2 agents, target 200k) — THE sibling-cliff decision"
LADDER=$(find "$HOME/glm53-nvfp4-eval" "$HOME/glm53-eval" "$DIR" -name "bench_agent_context.py" 2>/dev/null | head -1)
[ -z "$LADDER" ] && LADDER="$DIR/bench_agent_context.py"
python3 "$LADDER" --label exl3-retention --agents 2 --target-tokens 200000 \
  --model "$MODEL" --endpoint "$BASE" --out "$R/agentladder" 2>&1 | tail -4
SUM=$(ls "$R"/agentladder/*summary*.json 2>/dev/null | head -1)
if [ -n "$SUM" ]; then
  P50=$(python3 - "$SUM" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
def walk(o):
    if isinstance(o,dict):
        for k,v in o.items():
            if "ttft" in k.lower() and "p50" in k.lower(): return v
            r=walk(v)
            if r is not None: return r
    return None
print(walk(d))
PY
)
  say "  ladder TTFT p50 = ${P50}s (gate <= 3.0s; dense reference 155-160s)"
  python3 -c "import sys;sys.exit(0 if float('${P50:-999}')<=3.0 else 1)" && { say "  PASS: no sibling cliff"; PASS=$((PASS+1)); } || { say "  FAIL: cliff signature remains"; FAIL=$((FAIL+1)); }
else
  say "  FAIL: no ladder summary produced"; FAIL=$((FAIL+1))
fi

echo "============================================="
echo "GATES: $PASS passed / $FAIL failed"
echo "Decision: all gates PASS -> EXL3 promoted to second routable profile;"
echo "          Gate-1 FAIL -> fallback: set GLM53_APC_RETENTION_INTERVAL{,_SWA}= empty in files/.env, re-activate, rerun."
exit $FAIL
