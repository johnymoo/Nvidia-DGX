#!/usr/bin/env bash
# 互斥激活 20261006-tf-miaai-v18(v1.8 配方 33b50fd = v1.7.1 #75 修复 + 0078-0083;新镜像 miav18)
# 权重:官方 gated Mia-AiLab ablit@57edefd2(与 v17 相同,已预置);PARALLEL=8;端口/对外名与现网一致
# 启动机制变化:不再调用上游 start.sh/stop.sh,改用本 profile 的 docker compose 编排
#   (compose-up.sh:worker→head 顺序、就绪等待、SPLIT 重试、refit、smoke;compose-down.sh:存日志后 down)
# 回滚 = 激活 20261005-tf-miaai-v17-ablit(上游 start.sh 路径,原样保留)
set -uo pipefail
LLM="$HOME/project/LLM"; JAY="$HOME/project/glm53-tensorfold-spark"
MIA="$HOME/project/glm53-miaai-tf"; MIA6="$HOME/project/glm53-miaai-tf-v06"; MIA14="$HOME/project/glm53-miaai-tf-v14"; MIA15="$HOME/project/glm53-miaai-tf-v15"; MIA15B="$HOME/project/glm53-miaai-tf-v15-4bpw"; MIA15A="$HOME/project/glm53-miaai-tf-v15-ablit"; MIA17="$HOME/project/glm53-miaai-tf-v17"
SELF="$LLM/profiles/20261006-tf-miaai-v18"
log(){ echo "[profile:20261006-tf-miaai-v18] $*"; }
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
# 自己的 compose 栈(幂等;也清掉任何叫 glm53-flash-tf 的残留容器)
bash "$SELF/compose-down.sh" >/dev/null 2>&1 || true
bash "$HOME/project/LLM/profiles/20261111-tf-ds41-1017/compose-down.sh" >/dev/null 2>&1 || true
sleep 3
if ss -tln | grep -q ":8890 "; then log "FAIL: :8890 仍被占用,拒绝激活"; exit 1; fi
log "starting v18 stack via docker compose(官方 Mia ablit 权重已预置,首次加载 ~5min+内核编译)"
bash "$SELF/compose-up.sh"; rc=$?
(( rc == 0 )) || { log "FAIL: compose-up 异常退出 rc=$rc"; exit 1; }
_img=$(docker inspect --format "{{.Id}}" tensorfold-glm53:v0.6.0-miav18 2>/dev/null | cut -c8-15)
printf "profile=20261006-tf-miaai-v18\npath=%s\nimage=tensorfold-glm53:v0.6.0-miav18 sha256:%s\nrecipe=33b50fd (v1.8, 82+0090 patches, PARALLEL=8, compose)\nweights=Mia-AiLab/GLM-5.3-Flash-EXL3-4bpw-TensorFold-Ablit@57edefd2\nactivated=%s\nboot_id=%s\n" "$SELF" "$_img" "$(date "+%F %T")" "$(cat /proc/sys/kernel/random/boot_id)" > "$LLM/ACTIVE"
log "activated on :8890 (v1.8 配方, PARALLEL=8, 官方 Mia ablit 权重, THINKING 默认 0, docker compose 启动)"
