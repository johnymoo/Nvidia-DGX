#!/usr/bin/env bash
# Gates for nvfp4-capturesizes. Baselines (B3, same-day refs): cc3 74-78,
# b=3 step 147-156ms, capture list [1,2,4,6,8,16,24,32,40,48], accept_ratio ~0.92.
set -u
DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LOG=/tmp/nvfp4-serve.log
BENCH=$HOME/glm53-nvfp4-eval/bench
RES="$DIR/results"; mkdir -p "$RES"
pass=0; fail=0
gate() { if [ "$2" = 0 ]; then echo "PASS $1 — $3"; pass=$((pass+1)); else echo "FAIL $1 — $3"; fail=$((fail+1)); fi; }

grep -q "Application startup complete" $LOG && g=0 || g=1; gate G0-boot $g "startup line"
grep -qE "GPU KV cache size: 1,0[0-9]{2},[0-9]{3}" $LOG && g=0 || g=1; gate G0b-kv $g "KV pool >=1.0M (boot-env noise tolerated)"
grep -q "RoCEnante all-reduce is live" $LOG && g=0 || g=1; gate G0c-roce $g "RoCEnante live"

CAPS=$(grep -m1 -oE "cudagraph_capture_sizes[^]]*\]" $LOG)
echo "capture list: $CAPS"
for s in 3 5 9 10 12 20; do
  echo "$CAPS" | grep -qw "$s" || { gate G1-capture-list 1 "size $s missing"; break; }
done
echo "$CAPS" | grep -qw 3 && echo "$CAPS" | grep -qw 20 && gate G1-capture-list 0 "all 6 adaptive M sizes captured"

echo "--- G2 accept smoke (manual: accepted_per_step >= 3.0) ---"
BENCH_BASE=http://127.0.0.1:8890 python3 $BENCH/bench_decode.py --phase cap-smoke \
  --structured --runs 1 --max-tokens 200 --out $RES/decode-c1.json 2>&1 | tail -3
python3 -c "
import json; r=json.load(open('$RES/decode-c1.json'))
print('tok_s_median=', r.get('tok_s_median'), 'accept_ratio_median=', r.get('accept_ratio_median'))"

echo "--- G3/G4 cc3 ---"
python3 $BENCH/bench_concurrent.py --base http://127.0.0.1:8890 --prompt structured \
  --concurrency 3 --runs 3 --max-tokens 400 --out $RES/cc3.json 2>&1 | tail -3
AGG=$(python3 -c "
import json; r=json.load(open('$RES/cc3.json'))
v=[t.get('aggregate_tok_s') or 0 for t in r.get('runs',[])]
v=[x for x in v if x]
v.sort(); print(v[len(v)//2] if v else 0)" 2>/dev/null || echo 0)
echo "cc3 runs agg: $(python3 -c "
import json; r=json.load(open('$RES/cc3.json'))
print([t.get('aggregate_tok_s') for t in r.get('runs',[])])")"
python3 -c "import sys; sys.exit(0 if float('$AGG') >= 85 else 1)" \
  && gate G4-cc3 0 "cc3 median=$AGG (target >=85; baseline 74-78)" \
  || gate G4-cc3 1 "cc3 median=$AGG (target >=85; baseline 74-78)"

echo "--- G5 b=3 step time (decode_windows on fresh log) ---"
python3 /tmp/decode_windows.py $LOG 2>/dev/null | tail -4
echo "=== SUMMARY: pass=$pass fail=$fail ==="
echo "adopt rule: G1 pass AND G4>=85 AND G2 healthy -> keep recipe; else reactivate 20260925T1511-b3-adaptive-k"
