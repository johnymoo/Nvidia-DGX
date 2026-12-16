#!/usr/bin/env bash
# 互斥激活 tf-miaai-neko(MiaAI TensorFold 配方 + neko-legends abliterated 权重)
set -uo pipefail
LLM="$HOME/project/LLM"; JAY="$HOME/project/glm53-tensorfold-spark"; MIA="$HOME/project/glm53-miaai-tf"
log(){ echo "[profile:tf-miaai-neko] $*"; }
log "stopping all other LLM stacks"
bash "$LLM/bin/llm-common.sh" llm_stop_all >/dev/null 2>&1 || true
"$JAY/scripts/serve.sh" stop >/dev/null 2>&1 || true
"$MIA/stop.sh" >/dev/null 2>&1 || true
bash "$HOME/project/LLM/profiles/20261006-tf-miaai-v18/compose-down.sh" >/dev/null 2>&1 || true
bash "$HOME/project/LLM/profiles/20261009-tf-miaai-v110/compose-down.sh" >/dev/null 2>&1 || true
bash "$HOME/project/LLM/profiles/20261111-tf-ds41-1017/compose-down.sh" >/dev/null 2>&1 || true
sleep 3
if ss -tln | grep -q ":8890 "; then log "FAIL: :8890 仍被占用,拒绝激活"; exit 1; fi
log "starting miaai stack + neko weights (首启自动 prepare: 镜像/权重就绪检查)"
cd "$MIA" && ./start.sh
for i in $(seq 1 120); do
  curl -sf --max-time 3 http://127.0.0.1:8890/v1/models 2>/dev/null | grep -q "GLM-5.3" && break
  sleep 5
done
curl -sf http://127.0.0.1:8890/v1/models | grep -q "GLM-5.3" || { log "FAIL: :8890 无 GLM-5.3 模型"; exit 1; }
printf 'profile=tf-miaai-neko\npath=%s\nweights=neko-legends/GLM-5.3-Flash-Uncensored-EXL3@07135ec0\nactivated=%s\nboot_id=%s\n' "$MIA" "$(date '+%F %T')" "$(cat /proc/sys/kernel/random/boot_id)" > "$LLM/ACTIVE"
log "activated on :8890 (MiaAI recipe + neko 07135ec0)"
