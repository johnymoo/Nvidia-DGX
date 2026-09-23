#!/usr/bin/env bash
# Cooperative decode MoE overlay setup for the GLM-5.3-Flash EXL3 kit (2x GB10).
#
# Upstream quickstart (docs/cooperative-moe-quickstart.md) with the issue-#209
# self-validation path: nvcc non-determinism (-lineinfo timestamps) makes the
# upstream BINARY_SHA gate reject every clean rebuild, so `build` repins the
# freshly built hash (recording old->new + justification) and `gate` provides
# the numerical validation the repin requires (18-case CUDA integration test
# vs stock fused, on BOTH nodes, against the SERVING image).
#
# Run from the workspace Mac. Phases (split because the gate needs idle GPU):
#   build   CPU-only, safe while DS/GLM run: compile .so in the serving image,
#           repin prepare_profile.py, generate overlay, stage on both nodes
#   gate    needs idle GPU on BOTH nodes (DS and GLM stopped)
#   enable  after a passing gate: set EXL3_OVERLAY_HOST + coop profile in .env
#   disable back to stock (remove EXL3_OVERLAY_HOST, FAT_KERNEL=1)
#   status  digests, gate verdicts, .env state
#
# Window recipe:  (anytime)  coop-overlay.sh build
#                 window:    stop DS -> coop-overlay.sh gate -> coop-overlay.sh enable
#                            -> window-step.sh up   (benches as usual)
#                 rollback:  coop-overlay.sh disable  (+ restart serve)
set -euo pipefail

HEAD=${HEAD:-gb10}
REPO=/home/chriswang/glm53-eval/GLM-5.3-Flash-EXL3-2x-DGX-Sparks
RUN=/home/chriswang/glm53-eval/coop
CACHE=/home/chriswang/.cache/vllm-glm53-flash
WCACHE=/home/admin/.cache/vllm-glm53-flash
SLOT=${SLOT:-coop}
WORKER=admin@192.168.192.198
LOCAL_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")"/../../planning/01-raw/GLM-5.3-Flash-EXL3-2x-DGX-Sparks && pwd)"
EXL3_IN_VLLM=/usr/local/lib/python3.12/dist-packages/vllm/model_executor/layers/quantization/exl3.py
UPSTREAM_PIN=02aef45cd681b960a00afcd0749a4ab99e6c1bfe
UPSTREAM_BIN_SHA=aa3fe5e9387c7e0d42d685fb2ca8a5fb959ad956600236baac078a9076c17a1c

h() { ssh "$HEAD" "$*"; }
image() { h "grep -E '^IMAGE=' $REPO/.env | cut -d= -f2"; }

# ---------- build (CPU-only, safe anytime) ----------
cmd_build() {
  echo ">> syncing cooperative_moe sources + stock overlay from local clone"
  rsync -a "$LOCAL_REPO/extensions/cooperative_moe/" "$HEAD:$REPO/extensions/cooperative_moe/"
  rsync -a "$LOCAL_REPO/overlay/exl3.py" "$HEAD:$REPO/overlay/exl3.py"
  rsync -a "$LOCAL_REPO/tests/test_exl3_overlay.py" "$HEAD:$REPO/tests/test_exl3_overlay.py"
  local IMAGE; IMAGE="$(image)"
  echo ">> serving image: $IMAGE"
  h "IMAGE='$IMAGE' bash -s" <<REMOTE
set -euo pipefail
cd $REPO
mkdir -p $RUN/staged $RUN/build-out $RUN/logs
if [ ! -d $RUN/exllamav3 ]; then
  https_proxy=http://127.0.0.1:10810 http_proxy=http://127.0.0.1:10810 \
    git clone --filter=blob:none --no-checkout -q https://github.com/turboderp-org/exllamav3.git $RUN/exllamav3
fi
git -C $RUN/exllamav3 checkout --detach -q $UPSTREAM_PIN
git -C $RUN/exllamav3 archive $UPSTREAM_PIN exllamav3/exllamav3_ext | tar -x -C $RUN/staged
printf '%s\n' $UPSTREAM_PIN > $RUN/staged/.glm53_coop_upstream_pin
rm -rf $RUN/build-out; mkdir -p $RUN/build-out
LOG=$RUN/logs/build-\$(date +%Y%m%dT%H%M%SZ).log
docker run --rm --network none --cpus 4 --memory 8g --memory-swap 8g \
  --user "\$(id -u):\$(id -g)" \
  -v "$REPO/extensions/cooperative_moe:/src:ro" \
  -v "$RUN/staged:/upstream:ro" \
  -v "$RUN/build-out:/work" \
  --entrypoint bash "\$IMAGE" /src/build.sh /upstream /work > "\$LOG" 2>&1
SO_SHA=\$(sha256sum $RUN/build-out/cooperative_moe.so | cut -d' ' -f1)
echo "built .so digest: \$SO_SHA" | tee $RUN/so-digest.txt
if [ "\$SO_SHA" = "$UPSTREAM_BIN_SHA" ]; then
  echo "matches upstream pin - no repin needed"
else
  echo "differs from upstream pin ($UPSTREAM_BIN_SHA) - issue #209 path"
  echo ">> repinning prepare_profile.py BINARY_SHA + runtime.py SHA256 + ADAPTER_SHA"
  python3 - <<PYEOF
import re, pathlib, hashlib
new = "\$SO_SHA"
pp = pathlib.Path("$REPO/extensions/cooperative_moe/prepare_profile.py")
rt = pathlib.Path("$REPO/extensions/cooperative_moe/runtime.py")
s = rt.read_text()
s2, n = re.subn(r'"$UPSTREAM_BIN_SHA"', f'"{new}"', s)
assert n >= 1, "pin not found in runtime.py"
rt.write_text(s2)
adapter = hashlib.sha256(rt.read_bytes()).hexdigest()
p = pp.read_text()
p = re.sub(r'BINARY_SHA = "[0-9a-f]{64}"', f'BINARY_SHA = "{new}"', p, count=1)
p, n2 = re.subn(r'ADAPTER_SHA = "[0-9a-f]{64}"', f'ADAPTER_SHA = "{adapter}"', p)
assert n2 == 1, "ADAPTER_SHA not found in prepare_profile.py"
pp.write_text(p)
print("repinned runtime.py ->", new)
print("repinned ADAPTER_SHA ->", adapter)
PYEOF
  {
    echo "\$(date -u +%FT%TZ) repin \$SO_SHA (was pinned $UPSTREAM_BIN_SHA or earlier repin)"
    echo "  reason: issue #209 nvcc non-determinism (-lineinfo); validated by GPU gate before enable"
    echo "  image: \$IMAGE; upstream pin: $UPSTREAM_PIN; log: \$LOG"
  } >> $RUN/repin.log
fi
mkdir -p $CACHE/$SLOT
rm -f $CACHE/$SLOT/exl3-cooperative.py
install -m 644 $RUN/build-out/cooperative_moe.so $REPO/extensions/cooperative_moe/runtime.py $CACHE/$SLOT/
python3 $REPO/extensions/cooperative_moe/prepare_profile.py \
  --stock $REPO/overlay/exl3.py \
  --artifacts $CACHE/$SLOT \
  --runtime-directory /root/.cache/vllm/$SLOT \
  --output $CACHE/$SLOT/exl3-cooperative.py
install -m 644 $REPO/extensions/cooperative_moe/test_cuda_integration.py $CACHE/$SLOT/
install -m 644 $REPO/tests/test_exl3_overlay.py $CACHE/$SLOT/
(cd $CACHE/$SLOT && sha256sum cooperative_moe.so runtime.py exl3-cooperative.py test_cuda_integration.py test_exl3_overlay.py) > $CACHE/$SLOT/SHA256SUMS
ssh -n -o BatchMode=yes $WORKER "rm -rf $WCACHE/$SLOT && mkdir -p $WCACHE/$SLOT"
rsync -a $CACHE/$SLOT/cooperative_moe.so $CACHE/$SLOT/runtime.py $CACHE/$SLOT/exl3-cooperative.py \
  $CACHE/$SLOT/test_cuda_integration.py $CACHE/$SLOT/test_exl3_overlay.py $CACHE/$SLOT/SHA256SUMS \
  $WORKER:$WCACHE/$SLOT/ </dev/null
ssh -n -o BatchMode=yes $WORKER "cd $WCACHE/$SLOT && sha256sum -c SHA256SUMS > /dev/null" </dev/null
echo "BUILD-OK overlay=$CACHE/$SLOT/exl3-cooperative.py"
REMOTE
}

# ---------- gate (idle GPU on both nodes) ----------
cmd_gate() {
  local IMAGE; IMAGE="$(image)"
  echo ">> GPU gate on head + worker, serving image: $IMAGE"
  h "IMAGE='$IMAGE' bash -s" <<REMOTE
set -euo pipefail
if [ "\$(docker ps --format '{{.Names}}' | grep -cE 'dspark|glm53')" != "0" ]; then
  echo "REFUSE: dspark/glm53 containers still running on head" >&2; exit 9
fi
docker run --rm --network none --gpus all --cpus 2 --memory 8g --memory-swap 8g \
  -e GLM53_COOP_MAINTENANCE_TEST=1 -e MAX_JOBS=2 -e OMP_NUM_THREADS=1 \
  -e OPENBLAS_NUM_THREADS=1 -e PYTHONDONTWRITEBYTECODE=1 \
  -v $CACHE:/root/.cache/vllm \
  -v $CACHE/$SLOT/exl3-cooperative.py:$EXL3_IN_VLLM:ro \
  -v $CACHE/$SLOT/test_exl3_overlay.py:/opt/glm53/test_exl3_overlay.py:ro \
  -v $CACHE/$SLOT/test_cuda_integration.py:/opt/glm53/test_cuda_integration.py:ro \
  --entrypoint python3 "\$IMAGE" /opt/glm53/test_cuda_integration.py 2>&1 | tee $RUN/gate-head.log
test "\${PIPESTATUS[0]}" -eq 0
echo "GATE-HEAD-PASS \$(date -u +%FT%TZ) so=\$(cat $RUN/so-digest.txt | cut -d' ' -f4)" | tee -a $RUN/gate-verdict.txt
ssh -n -o BatchMode=yes $WORKER "IMAGE='\$IMAGE' bash -s" <<'WORKEREOF'
set -euo pipefail
if [ "\$(docker ps --format '{{.Names}}' | grep -cE 'dspark|glm53')" != "0" ]; then
  echo "REFUSE: containers running on worker" >&2; exit 9
fi
docker run --rm --network none --gpus all --cpus 2 --memory 8g --memory-swap 8g \
  -e GLM53_COOP_MAINTENANCE_TEST=1 -e MAX_JOBS=2 -e OMP_NUM_THREADS=1 \
  -e OPENBLAS_NUM_THREADS=1 -e PYTHONDONTWRITEBYTECODE=1 \
  -v /home/admin/.cache/vllm-glm53-flash:/root/.cache/vllm \
  -v /home/admin/.cache/vllm-glm53-flash/coop/exl3-cooperative.py:/usr/local/lib/python3.12/dist-packages/vllm/model_executor/layers/quantization/exl3.py:ro \
  -v /home/admin/.cache/vllm-glm53-flash/coop/test_exl3_overlay.py:/opt/glm53/test_exl3_overlay.py:ro \
  -v /home/admin/.cache/vllm-glm53-flash/coop/test_cuda_integration.py:/opt/glm53/test_cuda_integration.py:ro \
  --entrypoint python3 "$IMAGE" /opt/glm53/test_cuda_integration.py 2>&1 | tee /tmp/gate-worker.log
test "\${PIPESTATUS[0]}" -eq 0
WORKEREOF
echo "GATE-WORKER-PASS \$(date -u +%FT%TZ)" | tee -a $RUN/gate-verdict.txt
REMOTE
  echo "GATE-OK"
}

# ---------- enable / disable ----------
cmd_enable() {
  h "bash -s" <<REMOTE
set -euo pipefail
grep -q "GATE-WORKER-PASS" $RUN/gate-verdict.txt || { echo "REFUSE: no passing gate verdict in $RUN/gate-verdict.txt" >&2; exit 8; }
cp $REPO/.env $REPO/.env.bak-\$(date +%Y%m%dT%H%M%S)-precoop
sed -i 's|^EXL3_FAT_KERNEL=.*|EXL3_FAT_KERNEL=0|' $REPO/.env
grep -q '^EXL3_FUSED_MOE=' $REPO/.env || echo 'EXL3_FUSED_MOE=1' >> $REPO/.env
grep -q '^EXL3_TEMP_ROWS_FUSED=' $REPO/.env || echo 'EXL3_TEMP_ROWS_FUSED=32' >> $REPO/.env
sed -i '/^EXL3_OVERLAY_HOST=/d' $REPO/.env
echo "EXL3_OVERLAY_HOST=$CACHE/$SLOT/exl3-cooperative.py" >> $REPO/.env
grep -E '^(EXL3_FAT_KERNEL|EXL3_FUSED_MOE|EXL3_TEMP_ROWS_FUSED|EXL3_OVERLAY_HOST)' $REPO/.env
echo "ENABLE-OK (after boot verify: docker logs glm53-exl3-head | grep -F 'Fixed-shape cooperative MoE enabled')"
REMOTE
}

cmd_disable() {
  h "bash -s" <<REMOTE
set -euo pipefail
sed -i '/^EXL3_OVERLAY_HOST=/d' $REPO/.env
sed -i 's|^EXL3_FAT_KERNEL=.*|EXL3_FAT_KERNEL=1|' $REPO/.env
grep -E '^(EXL3_FAT_KERNEL|EXL3_OVERLAY_HOST)' $REPO/.env || true
echo "DISABLE-OK (stock E3 grouped path; staged artifacts remain but unselected)"
REMOTE
}

cmd_status() {
  h "bash -s" <<REMOTE
echo "== .env coop state =="
grep -E '^(EXL3_FAT_KERNEL|EXL3_FUSED_MOE|EXL3_TEMP_ROWS_FUSED|EXL3_OVERLAY_HOST|IMAGE|LOAD_FORMAT)' $REPO/.env || true
echo "== built .so =="; cat $RUN/so-digest.txt 2>/dev/null || echo "(not built)"
echo "== repin log =="; tail -6 $RUN/repin.log 2>/dev/null || echo "(no repin)"
echo "== gate verdicts =="; cat $RUN/gate-verdict.txt 2>/dev/null || echo "(no gate run)"
REMOTE
}

case "${1:-status}" in
  build)   cmd_build ;;
  gate)    cmd_gate ;;
  enable)  cmd_enable ;;
  disable) cmd_disable ;;
  status)  cmd_status ;;
  *) echo "Usage: $0 {build|gate|enable|disable|status}" >&2; exit 2 ;;
esac
