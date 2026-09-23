#!/usr/bin/env bash
# Rebuild the GLM-5.3-Flash EXL3 serving image on the head after a repo update
# (e.g. upstream PR #219 thin-decode kernels), then ship it to the worker.
#
# Mirrors start.sh build_image(): stamp = overlay_recipe_hash over
# Dockerfile+overlay+files+tests+ablit, passed as GLM53_RECIPE_STAMP build arg
# and verified against the image label afterwards.
#
# SAFETY: the exllamav3_ext recompile (MAX_JOBS=8 nvcc) needs >>10 GB free RAM.
# Refuses while dspark/glm53 containers run on the head (DS rank leaves only
# ~5 GB MemAvailable; the 0.89-util lesson). Run inside a window after
# `stop-deepseek-v4-flash-dspark.sh`, BEFORE window-step.sh up.
#
# After boot, opt in the new kernels with GLM53_EXL3_MOE_FAST=1 in .env
# (default off; TP2 only; fails closed at load if image lacks the kernels).
set -euo pipefail

HEAD=${HEAD:-gb10}
REPO=/home/chriswang/glm53-eval/GLM-5.3-Flash-EXL3-2x-DGX-Sparks
WORKER=admin@192.168.192.198

h() { ssh "$HEAD" "$*"; }

h "bash -s" <<REMOTE
set -euo pipefail
cd $REPO
if [ "\$(docker ps --format '{{.Names}}' | grep -cE 'dspark|glm53')" != "0" ]; then
  echo "REFUSE: dspark/glm53 containers running on head - run inside a window after DS stop" >&2
  exit 9
fi
AVAIL=\$(awk '/MemAvailable/{print int(\$2/1024)}' /proc/meminfo)
if [ "\$AVAIL" -lt 40000 ]; then
  echo "REFUSE: MemAvailable=\${AVAIL}MB < 40000MB - free memory first" >&2
  exit 9
fi
IMAGE=\$(grep -E '^IMAGE=' .env | cut -d= -f2)
STAMP=\$(
  {
    printf '%s\n' "$REPO/Dockerfile"
    find "$REPO/overlay" "$REPO/files" "$REPO/tests" "$REPO/ablit" \
      -type f \
      ! -path '*/__pycache__/*' \
      ! -path '*/.pytest_cache/*' \
      ! -path '*/ablit/transplant/*' \
      ! -path '*/files/nfs-server/*' \
      ! -path '*/files/nfs-share.sh' \
      ! -name '*.pyc' \
      2>/dev/null
  } | LC_ALL=C sort | xargs -d '\n' -r sha256sum | sha256sum | awk '{print \$1}'
)
echo ">> building \$IMAGE stamp=\${STAMP:0:12} (log: $REPO/logs/build-sm121.log)"
mkdir -p logs
docker build --build-arg "GLM53_RECIPE_STAMP=\$STAMP" -t "\$IMAGE" "$REPO" \
  > logs/build-sm121.log 2>&1 || { tail -n 40 logs/build-sm121.log >&2; exit 1; }
HAVE=\$(docker image inspect -f '{{ index .Config.Labels "glm53.recipe.stamp" }}' "\$IMAGE")
if [ "\$HAVE" != "\$STAMP" ]; then
  echo "ERROR: image stamp label \$HAVE != wanted \$STAMP" >&2
  exit 1
fi
echo ">> image built and stamp verified"
echo ">> shipping to worker (docker save | ssh docker load)"
docker save "\$IMAGE" | ssh -o BatchMode=yes $WORKER 'docker load' >/dev/null
HEAD_ID=\$(docker inspect -f '{{json .RootFS.Layers}}' "\$IMAGE" | md5sum | cut -d" " -f1)
WORKER_ID=\$(ssh -o BatchMode=yes $WORKER "docker inspect -f '{{json .RootFS.Layers}}' '\$IMAGE'" | md5sum | cut -d" " -f1)
# NOTE: image Ids are NOT comparable across these two docker stores (worker
# reports manifest digests); RootFS layer chains are the content identity.
if [ "\$HEAD_ID" != "\$WORKER_ID" ]; then
  echo "ERROR: worker RootFS mismatch: \$HEAD_ID vs \$WORKER_ID" >&2
  exit 1
fi
echo "REBUILD-OK image=\$IMAGE stamp=\${STAMP:0:12} id=\$HEAD_ID"
REMOTE
