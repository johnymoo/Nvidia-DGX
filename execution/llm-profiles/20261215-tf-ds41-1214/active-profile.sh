#!/usr/bin/env bash
# 互斥激活 20261215-tf-ds41-1214(DeepSeek-V4.1-Flash-1214 EXL3 v3 2.9bpw mul1,MiaAI-Lab 配方 v1214=f740dc9,
# 上游 TensorFold 83b5b7f1 dsv41-serve + 补丁 0001-0074;视觉 sidecar;窗口 524288 / 池 2097152;PARALLEL=4;端口 8890)
# 启动机制:docker compose(本 profile compose-up.sh/compose-down.sh),不用上游 start.sh
# 前提:transfer-from-x570.sh 已跑完(权重在两台 NVMe 上)。本脚本会先停全部栈,再跑上游 prepare.sh
#   (幂等;首次:Zig 镜像构建 + 镜像拷到 worker + rank0/1 Engram 打包 + Triton AOT 资产,需要安静的主机,预计 1h+),再 compose-up。
# 与 1017 的差异:1214 配方无 ABLIT 覆盖层,改用 VARIANT=derisked 整套 checkpoint;Engram 打包在各自 NVMe(无 NFS 卷);新增视觉/视频 sidecar。
# 回滚 = 激活 20261111-tf-ds41-1017(ABLIT=1 bash .../active-profile.sh),其权重/rank-cache/镜像均未动
set -uo pipefail
# VARIANT=stock(默认)| derisked(Mia-AiLab/...-1214-DERISKED-EXL3-v3-2.9bpw @ 74ebd4e1,Blackfrost DWM 去拒答;同镜像/Engram/引擎参数)
export VARIANT="${VARIANT:-stock}"
case "$VARIANT" in stock|derisked) ;; *) echo "VARIANT must be stock or derisked" >&2; exit 1 ;; esac
LLM="$HOME/project/LLM"
SELF="$LLM/profiles/20261215-tf-ds41-1214"
KIT="$HOME/project/dsv41-1214-tf"
IMAGE=tensorfold-dsv41:dsv41-mul1-tp2-132e8c093f4e
log(){ echo "[profile:20261215-tf-ds41-1214] $*"; }
log "stopping all other LLM stacks"
bash "$LLM/bin/llm-common.sh" llm_stop_all >/dev/null 2>&1 || true
bash "$LLM/profiles/20261111-tf-ds41-1017/compose-down.sh" >/dev/null 2>&1 || true
# older stacks, same list as the 1017 profile
for s in "$HOME/project/glm53-miaai-tf" "$HOME/project/glm53-miaai-tf-v06" "$HOME/project/glm53-miaai-tf-v14" "$HOME/project/glm53-miaai-tf-v15" \
         "$HOME/project/glm53-miaai-tf-v15-4bpw" "$HOME/project/glm53-miaai-tf-v15-ablit" "$HOME/project/glm53-miaai-tf-v17" "$HOME/project/glm53-miaai-tf-v110" \
         "$HOME/dsv41-eval/DeepSeek-v4.1-Flash-EXL3-2x-DGX-Sparks"; do
  [ -f "$s/stop.sh" ] && { bash "$s/stop.sh" >/dev/null 2>&1 || true; }
done
"$HOME/project/glm53-tensorfold-spark/scripts/serve.sh" stop >/dev/null 2>&1 || true
bash "$SELF/compose-down.sh" >/dev/null 2>&1 || true
sleep 3
if ss -tln | grep -q ":8890 "; then log "FAIL: :8890 仍被占用,拒绝激活"; exit 1; fi

if [[ "${SKIP_PREPARE:-0}" != 1 ]]; then
  log "[$VARIANT] running upstream prepare.sh (idempotent; first run builds the image and packs Engram -- long)"
  # generate_assets.sh git-clones from GitHub (host has no proxy; 2026-12-16 failure)
  ( cd "$KIT" && https_proxy=http://192.168.88.75:10808 http_proxy=http://192.168.88.75:10808 no_proxy=127.0.0.1,localhost,192.168.88.0/24,192.168.192.0/24,10.0.0.0/8 bash ./scripts/prepare.sh ) \
    || { log "FAIL: prepare.sh 失败(日志见上);未启动任何东西。回滚: bash $LLM/profiles/20261111-tf-ds41-1017/active-profile.sh"; exit 1; }
fi
[[ "$(docker image inspect -f '{{.Id}}' "$IMAGE" 2>/dev/null)" ]] || { log "FAIL: prepare 后镜像 $IMAGE 仍不存在(补丁集变了?重新生成 compose 的镜像 tag)"; exit 1; }

log "starting DS41-1214 stack ($VARIANT) via docker compose"
bash "$SELF/compose-up.sh"; rc=$?
(( rc == 0 )) || { log "FAIL: compose-up 异常退出 rc=$rc(回滚: bash $LLM/profiles/20261111-tf-ds41-1017/active-profile.sh)"; exit 1; }
case "$VARIANT" in
  stock)    WEIGHTS=Mia-AiLab/DeepSeek-V4.1-Flash-1214-EXL3-v3-2.9bpw@d6b31baf ;;
  derisked) WEIGHTS=Mia-AiLab/DeepSeek-V4.1-Flash-1214-DERISKED-EXL3-v3-2.9bpw@74ebd4e1 ;;
esac
_img=$(docker inspect --format "{{.Id}}" "$IMAGE" 2>/dev/null | cut -c8-15)
printf "profile=20261215-tf-ds41-1214\nvariant=%s\npath=%s\nimage=%s sha256:%s\nrecipe=MiaAI-Lab/DeepSeek-V4.1-Flash-1214-2x-DGX-Sparks 67f7fe4 (TensorFold 83b5b7f1 + 0001-0076 + 0081 (upstream PR #189), CONTEXT=524288, POOL=1572864, PARALLEL=4, session slots, session RAM 64M, vision on head (malloc tuning + 256 MiB LRU), memguard 2.0, compose)\nweights=%s + engram deepseek-ai/DeepSeek-V4.1-Flash-1214@1589ebaa\nactivated=%s\nboot_id=%s\n" \
  "$VARIANT" "$SELF" "$IMAGE" "$_img" "$WEIGHTS" "$(date "+%F %T")" "$(cat /proc/sys/kernel/random/boot_id)" > "$LLM/ACTIVE"
ln -sfn "$SELF" "$LLM/ACTIVE_DIR"
log "activated on :8890 (DS-V4.1-Flash-1214 EXL3 2.9bpw $VARIANT, thinking 默认开, reasoning high, 视觉 sidecar, docker compose 启动)"
