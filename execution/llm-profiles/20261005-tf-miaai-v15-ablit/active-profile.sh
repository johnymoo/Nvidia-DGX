#!/usr/bin/env bash
# 互斥激活 20261005-tf-miaai-v15-ablit(v1.5 配方 1576746,同镜像 miav15,权重切 bullerwins ablit@14858211)
# PARALLEL=8;weights-only 变体,SERVED_NAME 保持默认 GLM-5.3-Flash-EXL3 与现网兼容
# 回滚 = 激活 20261003-tf-miaai-v15-4bpw(现网 4bpw-TensorFold)或 20261003-tf-miaai-v15 / v14 / tf060
set -uo pipefail
LLM="$HOME/project/LLM"; JAY="$HOME/project/glm53-tensorfold-spark"
MIA="$HOME/project/glm53-miaai-tf"; MIA6="$HOME/project/glm53-miaai-tf-v06"; MIA14="$HOME/project/glm53-miaai-tf-v14"; MIA15="$HOME/project/glm53-miaai-tf-v15"; MIA15B="$HOME/project/glm53-miaai-tf-v15-4bpw"; MIA15A="$HOME/project/glm53-miaai-tf-v15-ablit"
log(){ echo "[profile:20261005-tf-miaai-v15-ablit] $*"; }
log "stopping all other LLM stacks"
bash "$LLM/bin/llm-common.sh" llm_stop_all >/dev/null 2>&1 || true
"$JAY/scripts/serve.sh" stop >/dev/null 2>&1 || true
"$MIA/stop.sh" >/dev/null 2>&1 || true
"$MIA6/stop.sh" >/dev/null 2>&1 || true
"$MIA14/stop.sh" >/dev/null 2>&1 || true
"$MIA15/stop.sh" >/dev/null 2>&1 || true
"$MIA15B/stop.sh" >/dev/null 2>&1 || true
"$HOME/project/glm53-miaai-tf-v17/stop.sh" >/dev/null 2>&1 || true
bash "$HOME/project/LLM/profiles/20261006-tf-miaai-v18/compose-down.sh" >/dev/null 2>&1 || true
bash "$HOME/project/LLM/profiles/20261009-tf-miaai-v110/compose-down.sh" >/dev/null 2>&1 || true
bash "$HOME/project/LLM/profiles/20261111-tf-ds41-1017/compose-down.sh" >/dev/null 2>&1 || true
sleep 3
if ss -tln | grep -q ":8890 "; then log "FAIL: :8890 仍被占用,拒绝激活"; exit 1; fi
log "starting v15-ablit stack (bullerwins ablit 权重首次加载 ~5min)"
cd "$MIA15A" && ./start.sh
for i in $(seq 1 540); do
  curl -sf --max-time 3 http://127.0.0.1:8890/v1/models 2>/dev/null | grep -q "GLM-5.3" && break
  sleep 10
done
curl -sf http://127.0.0.1:8890/v1/models | grep -q "GLM-5.3" || { log "FAIL: :8890 90min 内无 GLM-5.3 模型"; exit 1; }
_img=$(docker inspect --format "{{.Id}}" tensorfold-glm53:v0.6.0-miav15 2>/dev/null | cut -c8-15)
printf "profile=20261005-tf-miaai-v15-ablit\npath=%s\nimage=tensorfold-glm53:v0.6.0-miav15 sha256:%s\nrecipe=1576746 (v1.5, 71 patches, PARALLEL=8)\nweights=bullerwins/GLM-5.3-Flash-exl3-4bpw-ablit@14858211\nactivated=%s\nboot_id=%s\n" "$MIA15A" "$_img" "$(date "+%F %T")" "$(cat /proc/sys/kernel/random/boot_id)" > "$LLM/ACTIVE"
log "activated on :8890 (v1.5 配方, PARALLEL=8, bullerwins ablit 权重)"
