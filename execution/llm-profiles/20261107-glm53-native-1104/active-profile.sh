#!/usr/bin/env bash
# 互斥激活 20261107-glm53-native-1104(GLM-5.3-Flash-DGX-Sparks-1104 配方;TensorFold 原生 Zig 引擎
#   f350cd3e + 108 patches;EXL3 4bpw Ablit@57edefd2 硬链接农场(与现网 v110 同一 revision,零下载);
#   DFlash2 bf582e4e;PARALLEL=8;1M 窗口;端口/对外名与现网一致;THINKING 默认 off)
# 启动机制:本配方 start.sh(原生引擎自带编排:构建/校验/发 worker/双 rank/健康等待);回滚 = 激活
#   20261009-tf-miaai-v110(Python 引擎 v1.10,compose 原样保留)。
set -uo pipefail
LLM="$HOME/project/LLM"; JAY="$HOME/project/glm53-tensorfold-spark"
MIA="$HOME/project/glm53-miaai-tf"; MIA6="$HOME/project/glm53-miaai-tf-v06"; MIA14="$HOME/project/glm53-miaai-tf-v14"; MIA15="$HOME/project/glm53-miaai-tf-v15"; MIA15B="$HOME/project/glm53-miaai-tf-v15-4bpw"; MIA15A="$HOME/project/glm53-miaai-tf-v15-ablit"; MIA17="$HOME/project/glm53-miaai-tf-v17"
V18="$LLM/profiles/20261006-tf-miaai-v18"
V110="$LLM/profiles/20261009-tf-miaai-v110"
SELF="$LLM/profiles/20261107-glm53-native-1104"
log(){ echo "[profile:20261107-glm53-native-1104] $*"; }
log "stopping all other LLM stacks"
bash "$LLM/bin/llm-common.sh" llm_stop_all >/dev/null 2>&1 || true
"$JAY/scripts/serve.sh" stop >/dev/null 2>&1 || true
"$MIA/stop.sh" >/dev/null 2>&1 || true
"$MIA6/stop.sh" >/dev/null 2>&1 || true
"$MIA14/stop.sh" >/dev/null 2>&1 || true
"$MIA15/stop.sh" >/dev/null 2>&1 || true
"$MIA15B/stop.sh" >/dev/null 2>&1 || true
"$MIA15A/stop.sh" >/dev/null 2>&1 || true
"$MIA17/stop.sh" >/dev/null 2>&1 || true
bash "$V18/compose-down.sh" >/dev/null 2>&1 || true
bash "$V110/compose-down.sh" >/dev/null 2>&1 || true
bash "$SELF/stop-stack.sh" >/dev/null 2>&1 || true
bash "$HOME/project/LLM/profiles/20261111-tf-ds41-1017/compose-down.sh" >/dev/null 2>&1 || true
sleep 3
if ss -tln | grep -q ":8890 "; then log "FAIL: :8890 仍被占用,拒绝激活"; exit 1; fi
log "starting 1104 native stack via recipe start.sh (Ablit 权重已预置硬链接,首次加载 ~5min)"
bash "$HOME/project/glm53-native-1104/start.sh"; rc=$?
(( rc == 0 )) || { log "FAIL: start.sh 异常退出 rc=$rc"; exit 1; }
_img=$(docker inspect --format "{{.Id}}" tensorfold-glm53-spark:3596382945a8 2>/dev/null | cut -c8-15)
printf "profile=20261107-glm53-native-1104\npath=%s\nimage=tensorfold-glm53-spark:3596382945a8 sha256:%s\nrecipe=GLM-5.3-Flash-DGX-Sparks-1104 @02dac38 (TF native f350cd3e, 108 patches, PARALLEL=8, ABLIT-weights local)\nweights=Mia-AiLab/GLM-5.3-Flash-EXL3-4bpw-TensorFold-Ablit@57edefd2 (hardlink farm)\nactivated=%s\nboot_id=%s\n" "$SELF" "$_img" "$(date "+%F %T")" "$(cat /proc/sys/kernel/random/boot_id)" > "$LLM/ACTIVE"
log "activated on :8890 (1104 原生引擎, PARALLEL=8, Ablit 权重, THINKING 默认 off)"
