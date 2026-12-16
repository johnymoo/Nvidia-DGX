#!/usr/bin/env bash
# Gates for exl3-kv-unlock. Reference (9/25 window @500k): pool 631,616 = 1.26x,
# accept/step 7.0, MNBT 7168. Usage: run-gates.sh [A|B] (default A)
set -uo pipefail
LEG=${1:-A}
BASE=${BASE:-http://127.0.0.1:18888}
DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
R="$DIR/results"; mkdir -p "$R"
LOG=/tmp/exl3-serve.log
BENCH=$HOME/glm53-nvfp4-eval/bench
PASS=0; FAIL=0
say(){ echo "== $*"; }

say "G0 boot sanity"
grep -E "GPU KV cache size|Application startup complete" "$LOG" | tail -2
ERRS=$(grep -icE "Traceback|CUDA out of memory|retry counter exceeded" "$LOG")
[ "$ERRS" -eq 0 ] && { say "  PASS no error lines"; PASS=$((PASS+1)); } || { say "  FAIL $ERRS error lines"; FAIL=$((FAIL+1)); }
curl -s -m 5 -o /dev/null -w "health:%{http_code}\n" "$BASE/health" || true
echo "host MemAvailable: head $(awk '/MemAvailable/{print int($2/1048576)}' /proc/meminfo)G worker $(ssh -n admin@192.168.192.198 "awk '/MemAvailable/{print int(\$2/1048576)}' /proc/meminfo")G"

say "G1 KV capacity (THE decision)"
grep -iE "kv.?capacity|usable block|cached-conversation|per KV-cache group" "$LOG" | tail -8 | tee "$R/kv-capacity-leg$LEG.txt" || true
POOL=$(grep -oE "GPU KV cache size: [0-9]+" "$LOG" | tail -1 | grep -oE "[0-9]+")
if [ -n "$POOL" ]; then
  MULT=$(python3 -c "print(round($POOL/500000,3))")
  say "  pool=$POOL mult=${MULT}x (9/25: 631616=1.263x; goal 2.0x; legA hope >=1.4x)"
  python3 -c "import sys;sys.exit(0 if $POOL>=700000 else 1)" && { say "  PASS pool>=700k"; PASS=$((PASS+1)); } || { say "  (gate) pool<700k — record, decide by leg"; FAIL=$((FAIL+1)); }
else
  say "  no KV size line yet"; FAIL=$((FAIL+1))
fi

export BENCH_BASE="$BASE"
say "G2 DFlash2 acceptance (>=5.5; 9/25 was 7.0)"
python3 "$BENCH/bench_decode.py" --phase count-1-200 --structured --runs 3 --max-tokens 200 \
  --out "$R/g-count200-leg$LEG.json" 2>&1 | tail -1
A=$(python3 -c "import json;print(json.load(open('$R/g-count200-leg$LEG.json')).get('accepted_per_step_median'))" 2>/dev/null || echo 0)
python3 -c "import sys;sys.exit(0 if float('$A')>=5.5 else 1)" && { say "  PASS accept/step $A"; PASS=$((PASS+1)); } || { say "  FAIL accept/step $A"; FAIL=$((FAIL+1)); }

say "reference suite (9/25 ref: prose 31.3 / cc4 struct 165 / cc4 think-on 61.9)"
python3 "$BENCH/bench_decode.py" --phase prose-c1 --runs 3 --max-tokens 400 --out "$R/g-prose-leg$LEG.json" 2>&1 | tail -1
MODEL=$(curl -s -m 5 "$BASE/v1/models" | python3 -c "import json,sys;print(json.load(sys.stdin)['data'][0]['id'])" 2>/dev/null)
python3 "$BENCH/bench_concurrent.py" --base "$BASE" --model "$MODEL" --prompt structured --concurrency 4 --runs 3 --out "$R/g-cc4-leg$LEG.json" 2>&1 | tail -1

if [ "$LEG" = "B" ]; then
  say "leg B extra: prefill ladder (MNBT 2048 cost check; 9/25 8k/16k/32k ref from kit history)"
  python3 "$BENCH/bench_prefill_ladder.py" --base "$BASE" --model "$MODEL" --out "$R/g-prefill-legB.json" 2>&1 | tail -3 || true
fi
say "SUMMARY leg$LEG: pass=$PASS fail=$FAIL"
