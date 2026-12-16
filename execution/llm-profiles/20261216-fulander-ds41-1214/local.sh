# local overrides (fulander-gb10-header) -- DeepSeek-V4.1-Flash-1214 EXL3 v3 2.9bpw mul1 (MiaAI-Lab recipe main @ 67f7fe4, 2026-12-16)
# Launch: upstream ./start.sh / ./stop.sh (this pair runs nothing else).
# head  = fulander-gb10-header  CX7 enp1s0f1np1 / rocep1s0f1  192.168.192.200
# worker= fulander-gb10-worker  CX7 enp1s0f0np0 / rocep1s0f0  192.168.192.177 (ssh over CX7)
# 2026-12-16: moved to 67f7fe4; the local SESSION_SLOTS passthrough patch in config.sh is upstream now (1c2f611), so
# config.sh is stock again (old diff kept in ~/project/dsv41-1214-tf.config.sh.session-slots.diff). Tuning below kept as found.
WORKER=fulander@192.168.192.177
FABRIC_PEER=192.168.192.177
# VARIANT: derisked (default here) | stock  -> upstream DERISKED=1|0 (also sets MODEL_REPO and SERVED_NAME)
VARIANT="${VARIANT:-derisked}"
case "$VARIANT" in
  stock)    DERISKED=0; _m=DeepSeek-V4.1-Flash-1214-EXL3-v3-2.9bpw;          MODEL_REVISION=d6b31baf100cc5952ca854a1111f7bbf0bf7545f ;;
  derisked) DERISKED=1; _m=DeepSeek-V4.1-Flash-1214-DERISKED-EXL3-v3-2.9bpw; MODEL_REVISION=74ebd4e12d3ab35b9ff3e4c9eb0f81baab623049 ;;
  *) echo "local.sh: VARIANT must be stock or derisked, not $VARIANT" >&2; return 1 2>/dev/null || exit 1 ;;
esac
MODEL_DIR=$HOME/models/hf/$_m
WORKER_MODEL_DIR=/home/fulander/models/hf/$_m
unset _m
PORT=8890
CONTEXT=524288
# 1.5M KV pool (matches upstream 52e2cee default; frees ~0.88 GiB/rank under multi-stream + vision).
POOL_TOKENS=1572864
PARALLEL=4
# Enable session/prompt-state store across all PARALLEL=4 slots (upstream disables sessions when slots > 1).
SESSION_SLOTS=1
# Bound resident session RAM per slot (default 256 MiB x 4 slots = 1 GiB); older states spill to NVMe /sessions.
SESSION_RAM_MIB=64
# Run vision sidecar on the worker over CX7 to keep ~0.7 GiB headroom on the memory-tight header.
VISION_ON_WORKER=1
VISION_MALLOC_TUNING=1   # upstream PR #201: vision sidecar only
VISION_CACHE_MIB=256     # upstream PR #206: CPU LRU embedding cache
# Match gb10 profiles: memguard soft floor 2.5 GiB (hard floor 1 GiB).
MEMGUARD_GIB=2.5
MASTER_PORT=29630
CONTAINER_NAME=dsv41-1214-exl3-tf
HF_HUB_OFFLINE=1
# second CX7 rail (P2 twins) has no IPv4: single rail
NCCL_RAILS=1
export PATH="$HOME/.local/bin:$PATH"
