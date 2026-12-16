#!/usr/bin/env bash
# 互斥激活 20261002-tf-miaai-tf060(MiaAI 配方 HEAD 92bf731=v1.3.2,TF 0.6.0 镜像 v0.6.0-ae8d1c789b47)
# 升级自 20261001-tf-miaai-recipe(TF 0.5.0);回滚 = 激活 20261001-tf-miaai-recipe
set -uo pipefail
LLM="$HOME/project/LLM"; JAY="$HOME/project/glm53-tensorfold-spark"
MIA="$HOME/project/glm53-miaai-tf"; MIA6="$HOME/project/glm53-miaai-tf-v06"; MIA14="$HOME/project/glm53-miaai-tf-v14"; MIA15="$HOME/project/glm53-miaai-tf-v15"; MIA15B="$HOME/project/glm53-miaai-tf-v15-4bpw"
log(){ echo "[profile:20261002-tf-miaai-tf060] $*"; }
log "stopping all other LLM stacks"
bash "$LLM/bin/llm-common.sh" llm_stop_all >/dev/null 2>&1 || true
"$JAY/scripts/serve.sh" stop >/dev/null 2>&1 || true
"$MIA/stop.sh" >/dev/null 2>&1 || true
"$MIA6/stop.sh" >/dev/null 2>&1 || true
"$MIA14/stop.sh" >/dev/null 2>&1 || true
"$MIA15/stop.sh" >/dev/null 2>&1 || true
"$MIA15B/stop.sh" >/dev/null 2>&1 || true
"$HOME/project/glm53-miaai-tf-v15-ablit/stop.sh" >/dev/null 2>&1 || true
"$HOME/project/glm53-miaai-tf-v17/stop.sh" >/dev/null 2>&1 || true
bash "$HOME/project/LLM/profiles/20261006-tf-miaai-v18/compose-down.sh" >/dev/null 2>&1 || true
bash "$HOME/project/LLM/profiles/20261009-tf-miaai-v110/compose-down.sh" >/dev/null 2>&1 || true
bash "$HOME/project/LLM/profiles/20261111-tf-ds41-1017/compose-down.sh" >/dev/null 2>&1 || true
sleep 3
if ss -tln | grep -q ":8890 "; then log "FAIL: :8890 仍被占用,拒绝激活"; exit 1; fi
log "starting tf060 stack (新镜像首启会重编译内核;若 TF 0.6.0 不认 0.5.0 prepared 会自动重建 ~1h)"
cd "$MIA6" && ./start.sh
for i in $(seq 1 540); do
  curl -sf --max-time 3 http://127.0.0.1:8890/v1/models 2>/dev/null | grep -q "GLM-5.3" && break
  sleep 10
done
curl -sf http://127.0.0.1:8890/v1/models | grep -q "GLM-5.3" || { log "FAIL: :8890 90min 内无 GLM-5.3 模型"; exit 1; }
_img=$(docker inspect --format "{{.Id}}" tensorfold-glm53:v0.6.0 2>/dev/null | cut -c8-15)
printf 'profile=20261002-tf-miaai-tf060\npath=%s\nimage=tensorfold-glm53:v0.6.0 sha256:%s\nrecipe=92bf731 (v1.3.2 + local 0054)\nweights=Mia-AiLab/GLM-5.3-Flash-EXL3-TR3-4bpw@024db9f7\nactivated=%s\nboot_id=%s\n' "$MIA6" "$_img" "$(date '+%F %T')" "$(cat /proc/sys/kernel/random/boot_id)" > "$LLM/ACTIVE"
log "activated on :8890 (TensorFold 0.6.0 + 54 patches, Mia TR3-4bpw)"
