#!/usr/bin/env bash
# Gates for the exactm-regimes window. Run AFTER boot completes.
# Baselines (2026-09-25/26, B3 boot ca953c57): cc3 aggregate 78 (< c2 91),
# b=3 step 147ms vs 122ms bandwidth model, 658 capacity-regime warnings.
set -u
DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
LOG=/tmp/nvfp4-serve.log
TARGET=/usr/local/lib/python3.12/dist-packages/vllm/model_executor/kernels/linear/b12x_blockscaled.py
BENCH=$HOME/glm53-nvfp4-eval/bench
RES="$DIR/results"; mkdir -p "$RES"
pass=0; fail=0; warn=0
gate() { if [ "$2" = 0 ]; then echo "PASS $1 — $3"; pass=$((pass+1)); else echo "FAIL $1 — $3"; fail=$((fail+1)); fi; }

grep -q "Application startup complete" $LOG && g=0 || g=1; gate G0-boot $g "startup line"
grep -q "GPU KV cache size: 1,061,538" $LOG && g=0 || g=1; gate G0b-kv $g "KV pool 1,061,538 tok"
grep -q "RoCEnante all-reduce is live" $LOG && g=0 || g=1; gate G0c-roce $g "RoCEnante live"

n=$(docker exec vllm_node grep -c "spark-local exactm window" $TARGET 2>/dev/null || true)
[ "${n:-0}" -ge 1 ] && g=0 || g=1; gate G1-mount $g "patched file mounted in container (found=$n)"

echo "--- G2 accept smoke (count-1-200, manual threshold: accepted_per_step >= 3.0 healthy; <= 3.0 => bad boot, reboot) ---"
BENCH_BASE=http://127.0.0.1:8890 python3 $BENCH/bench_decode.py --phase count-smoke \
  --structured --runs 1 --max-tokens 200 --out $RES/decode-c1.json 2>&1 | tail -4
python3 -c "
import json; r=json.load(open('$RES/decode-c1.json'))
print('tok_s_median=', r.get('tok_s_median'), 'accept_ratio_median=', r.get('accept_ratio_median'))"

echo "--- G3/G4 cc3 (3-way concurrent, structured) ---"
python3 $BENCH/bench_concurrent.py --base http://127.0.0.1:8890 --prompt structured \
  --concurrency 3 --runs 3 --max-tokens 400 --out $RES/cc3.json 2>&1 | tail -3
AGG=$(python3 -c "
import json; r=json.load(open('$RES/cc3.json'))
print(r.get('median_aggregate_tok_s') or 0)" 2>/dev/null || echo 0)
python3 -c "import sys; sys.exit(0 if float('$AGG') >= 88 else 1)" \
  && gate G4-cc3 0 "median_aggregate_tok_s=$AGG (target >= 88; baseline 78; c2 ref 91)" \
  || gate G4-cc3 1 "median_aggregate_tok_s=$AGG (target >= 88; baseline 78; c2 ref 91)"

W=$(grep -c "were not declared" $LOG || true)
[ "${W:-0}" -eq 0 ] && g=0 || g=1
gate G3-no-capacity-warnings $g "capacity-regime warnings after benches = ${W:-0} (baseline boot: 658)"

echo "=== SUMMARY: pass=$pass fail=$fail (G2 is manual-judgment) ==="
echo "decision rule: adopt if G3=0 AND G4>=88 AND G2 healthy; else deactivate.sh"
