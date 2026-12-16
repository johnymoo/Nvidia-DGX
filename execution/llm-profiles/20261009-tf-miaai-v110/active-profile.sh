#!/usr/bin/env bash
# 互斥激活 20261009-tf-miaai-v110(v1.10 配方 7d42f90 = v1.8 + 0084-0097:anthropic API/长上下文 decode+prefill/
#   spill tier/kept-state 限制/NUCLEUS_UNION 默认开;新镜像 miav110;本地 0100 usage chunk,原 0090 改号)
# 权重:官方 gated Mia-AiLab ablit@57edefd2(与 v18 相同,已预置);PARALLEL=8;端口/对外名与现网一致
# 启动机制:docker compose 编排(worker→head、就绪等待、SPLIT 重试、refit、smoke),同 v18
# 回滚 = 激活 20261006-tf-miaai-v18(compose 编排,原样保留,零下载零构建)
set -uo pipefail
LLM="$HOME/project/LLM"; JAY="$HOME/project/glm53-tensorfold-spark"
MIA="$HOME/project/glm53-miaai-tf"; MIA6="$HOME/project/glm53-miaai-tf-v06"; MIA14="$HOME/project/glm53-miaai-tf-v14"; MIA15="$HOME/project/glm53-miaai-tf-v15"; MIA15B="$HOME/project/glm53-miaai-tf-v15-4bpw"; MIA15A="$HOME/project/glm53-miaai-tf-v15-ablit"; MIA17="$HOME/project/glm53-miaai-tf-v17"
V18="$LLM/profiles/20261006-tf-miaai-v18"
SELF="$LLM/profiles/20261009-tf-miaai-v110"
log(){ echo "[profile:20261009-tf-miaai-v110] $*"; }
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
# 上一代 compose 栈(v18)也停掉(幂等;container 同名,兜底双保险)
bash "$V18/compose-down.sh" >/dev/null 2>&1 || true
# 自己的 compose 栈(幂等;也清掉任何叫 glm53-flash-tf 的残留容器)
bash "$SELF/compose-down.sh" >/dev/null 2>&1 || true
bash "$HOME/project/LLM/profiles/20261111-tf-ds41-1017/compose-down.sh" >/dev/null 2>&1 || true
sleep 3
if ss -tln | grep -q ":8890 "; then log "FAIL: :8890 仍被占用,拒绝激活"; exit 1; fi
log "starting v110 stack via docker compose(官方 Mia ablit 权重已预置,首次加载 ~5min+内核编译)"
bash "$SELF/compose-up.sh"; rc=$?
(( rc == 0 )) || { log "FAIL: compose-up 异常退出 rc=$rc"; exit 1; }
_img=$(docker inspect --format "{{.Id}}" tensorfold-glm53:v0.6.0-miav110 2>/dev/null | cut -c8-15)
printf "profile=20261009-tf-miaai-v110\npath=%s\nimage=tensorfold-glm53:v0.6.0-miav110 sha256:%s\nrecipe=7d42f90 (v1.10, 96+0100 patches, PARALLEL=8, compose)\nweights=Mia-AiLab/GLM-5.3-Flash-EXL3-4bpw-TensorFold-Ablit@57edefd2\nactivated=%s\nboot_id=%s\n" "$SELF" "$_img" "$(date "+%F %T")" "$(cat /proc/sys/kernel/random/boot_id)" > "$LLM/ACTIVE"
log "activated on :8890 (v1.10 配方, PARALLEL=8, 官方 Mia ablit 权重, THINKING 默认 0, docker compose 启动)"
