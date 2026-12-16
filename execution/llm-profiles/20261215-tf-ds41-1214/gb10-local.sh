# local overrides (gb10, 2026-12-16) -- DeepSeek-V4.1-Flash-1214 EXL3 v3 2.9bpw mul1, MiaAI-Lab recipe main @ 67f7fe4
# NOTE: launch is OUR docker compose stack (~/project/LLM/profiles/20261215-tf-ds41-1214/), NOT upstream start.sh;
#       scripts/prepare.sh is used for image build / weight sync / Engram packing / AOT assets only.
# History: 12-16 f740dc9 -> f0e2a37 (+ local SESSION_SLOTS passthrough) -> 67f7fe4 (passthrough upstream since 1c2f611;
#          config.sh is stock again, old local diff kept in ~/project/dsv41-1214-tf.config.sh.f0e2a37-local.diff).
#          KV_SPLIT=1 rolled back (upstream #173 BOS flood); PARALLEL back to 4 (same envelope as 1017: 4 slots x 512K, ~1.5M pool).
WORKER=admin@192.168.192.198
FABRIC_PEER=192.168.192.198
# VARIANT: stock | derisked  -> upstream DERISKED=0|1 (selects MODEL_REPO); served name kept stable across variants
VARIANT="${VARIANT:-stock}"
case "$VARIANT" in
  stock)    DERISKED=0; _m=DeepSeek-V4.1-Flash-1214-EXL3-v3-2.9bpw;          MODEL_REVISION=d6b31baf100cc5952ca854a1111f7bbf0bf7545f ;;
  derisked) DERISKED=1; _m=DeepSeek-V4.1-Flash-1214-DERISKED-EXL3-v3-2.9bpw; MODEL_REVISION=74ebd4e12d3ab35b9ff3e4c9eb0f81baab623049 ;;
  *) echo "local.sh: VARIANT must be stock or derisked, not $VARIANT" >&2; return 1 2>/dev/null || exit 1 ;;
esac
MODEL_DIR=$HOME/models/hf/$_m
WORKER_MODEL_DIR=/home/admin/models/hf/$_m
unset _m
SERVED_NAME=DeepSeek-V4.1-Flash-1214
# house rule: external port 8890 (same as every LLM profile)
PORT=8890
CONTEXT=524288
PARALLEL=4
# 1.5M shared pool (= upstream default since 52e2cee): 4 slots, each up to 512K; a 4th full-512K stream queues (as on 1017)
POOL_TOKENS=1572864
# do NOT set 1 until upstream #173 (BOS flood under concurrent streams with split KV) is fixed
KV_SPLIT=0
# prefix KV caching across all 4 slots (upstream default 1 since 1c2f611)
SESSION_SLOTS=1
# bound resident session RAM per slot (default 256 MiB x 4 = 1 GiB); older states spill to NVMe /sessions
SESSION_RAM_MIB=64
# vision sidecar next to rank 0 on the head (2026-12-16: with it on the worker, rank 1 predicted worst point was 2.89 GiB and memguard killed rank 1 under 4x479K)
VISION_ON_WORKER=1   # 2026-12-16 23:xx: head headroom (0081 boot: head worst 2.40 GiB, memguard kill)
MEMGUARD_GIB=2.0   # upstream default = engine hard floor (FLOOR_HARD_GIB 2.0); was 2.5 -> rank 1 killed at 2.43 GiB
# distinct rendezvous port from the 1017 stack (29620) and GLM (29551)
MASTER_PORT=29630
# own container name + state dir: keep the 1017 profile (rollback) untouched
CONTAINER_NAME=dsv41-1214-exl3-tf
STATE_DIR=$HOME/.local/state/dsv41-1214
HF_HUB_OFFLINE=1
# single CX7 rail in use (second twin has no IPv4)
NCCL_RAILS=1
export PATH="$HOME/.local/bin:$PATH"
