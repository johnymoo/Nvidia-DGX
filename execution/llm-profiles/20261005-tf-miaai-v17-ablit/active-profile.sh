#!/usr/bin/env bash
# 互斥激活 20261005-tf-miaai-v17-ablit(v1.7 配方 eba1a321 = v1.6 补丁 0071-0075 + ABLIT 配方支持;新镜像 miav17)
# 权重:官方 gated Mia-AiLab ablit@57edefd2(x570 预置,免 token 直读);PARALLEL=8;端口/对外名与现网一致
# 注意:MODEL_ID==ABLIT_ID,上游 v1.7 对 ablit 权重 THINKING 默认 0(官方推荐直答);THINKING=1 可覆盖
# 回滚 = 激活 20261003-tf-miaai-v15-4bpw(标准 4bpw,乱码 A/B 基线腿)或 20261005-tf-miaai-v15-ablit(bullerwins)等
set -uo pipefail
LLM="$HOME/project/LLM"; JAY="$HOME/project/glm53-tensorfold-spark"
MIA="$HOME/project/glm53-miaai-tf"; MIA6="$HOME/project/glm53-miaai-tf-v06"; MIA14="$HOME/project/glm53-miaai-tf-v14"; MIA15="$HOME/project/glm53-miaai-tf-v15"; MIA15B="$HOME/project/glm53-miaai-tf-v15-4bpw"; MIA15A="$HOME/project/glm53-miaai-tf-v15-ablit"; MIA17="$HOME/project/glm53-miaai-tf-v17"
log(){ echo "[profile:20261005-tf-miaai-v17-ablit] $*"; }
log "stopping all other LLM stacks"
bash "$LLM/bin/llm-common.sh" llm_stop_all >/dev/null 2>&1 || true
"$JAY/scripts/serve.sh" stop >/dev/null 2>&1 || true
"$MIA/stop.sh" >/dev/null 2>&1 || true
"$MIA6/stop.sh" >/dev/null 2>&1 || true
"$MIA14/stop.sh" >/dev/null 2>&1 || true
"$MIA15/stop.sh" >/dev/null 2>&1 || true
"$MIA15B/stop.sh" >/dev/null 2>&1 || true
"$MIA15A/stop.sh" >/dev/null 2>&1 || true
bash "$HOME/project/LLM/profiles/20261006-tf-miaai-v18/compose-down.sh" >/dev/null 2>&1 || true
bash "$HOME/project/LLM/profiles/20261009-tf-miaai-v110/compose-down.sh" >/dev/null 2>&1 || true
bash "$HOME/project/LLM/profiles/20261111-tf-ds41-1017/compose-down.sh" >/dev/null 2>&1 || true
sleep 3
if ss -tln | grep -q ":8890 "; then log "FAIL: :8890 仍被占用,拒绝激活"; exit 1; fi
log "starting v17-ablit stack (官方 Mia ablit 权重已预置,首次加载 ~5min+内核编译)"
cd "$MIA17" && ./start.sh || { log "FAIL: start.sh 异常退出 rc=$?"; exit 1; }
for i in $(seq 1 540); do
  curl -sf --max-time 3 http://127.0.0.1:8890/v1/models 2>/dev/null | grep -q "GLM-5.3" && break
  sleep 10
done
curl -sf http://127.0.0.1:8890/v1/models | grep -q "GLM-5.3" || { log "FAIL: :8890 90min 内无 GLM-5.3 模型"; exit 1; }
_img=$(docker inspect --format "{{.Id}}" tensorfold-glm53:v0.6.0-miav17 2>/dev/null | cut -c8-15)
printf "profile=20261005-tf-miaai-v17-ablit\npath=%s\nimage=tensorfold-glm53:v0.6.0-miav17 sha256:%s\nrecipe=eba1a321 (v1.7, 76 patches, PARALLEL=8)\nweights=Mia-AiLab/GLM-5.3-Flash-EXL3-4bpw-TensorFold-Ablit@57edefd2\nactivated=%s\nboot_id=%s\n" "$MIA17" "$_img" "$(date "+%F %T")" "$(cat /proc/sys/kernel/random/boot_id)" > "$LLM/ACTIVE"
log "activated on :8890 (v1.7 配方, PARALLEL=8, 官方 Mia ablit 权重, THINKING 默认 0)"
