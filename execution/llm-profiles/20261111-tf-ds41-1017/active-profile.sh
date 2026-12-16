#!/usr/bin/env bash
# 互斥激活 20261111-tf-ds41-1017(DeepSeek-V4.1-Flash-1017 EXL3 EAQ v1,MiaAI-Lab 配方 c7f2b85,TensorFold 原生 Zig 引擎)
# 权重:checkpoint 196GiB + Engram 表(shard 47/48)189GiB,均自 x570 预置;窗口 524288;PARALLEL=4;端口 8890
# 启动机制:docker compose(本 profile compose-up.sh/compose-down.sh),不用上游 start.sh
# 已知偏差(相对上游 README):双机 GPU 不锁频(worker 无免密 sudo,锁频需 root;两卡同为 3003 上限自由加速,
#   等价条件满足;若实测出现双卡节奏失配,先查 clocks_event_reasons 再考虑补 worker sudo)
# 回滚 = 激活 GLM 侧 profile(如 20261009-tf-miaai-v110)或其余任一;本 profile 不占用即让位
set -uo pipefail
LLM="$HOME/project/LLM"; JAY="$HOME/project/glm53-tensorfold-spark"
MIA="$HOME/project/glm53-miaai-tf"; MIA6="$HOME/project/glm53-miaai-tf-v06"; MIA14="$HOME/project/glm53-miaai-tf-v14"; MIA15="$HOME/project/glm53-miaai-tf-v15"; MIA15B="$HOME/project/glm53-miaai-tf-v15-4bpw"; MIA15A="$HOME/project/glm53-miaai-tf-v15-ablit"; MIA17="$HOME/project/glm53-miaai-tf-v17"; MIA110="$HOME/project/glm53-miaai-tf-v110"
SELF="$LLM/profiles/20261111-tf-ds41-1017"
log(){ echo "[profile:20261111-tf-ds41-1017] $*"; }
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
[ -d "$MIA110" ] && bash "$MIA110/stop.sh" >/dev/null 2>&1 || true
bash "$HOME/dsv41-eval/DeepSeek-v4.1-Flash-EXL3-2x-DGX-Sparks/stop.sh" >/dev/null 2>&1 || true
# 自己的 compose 栈(幂等)
bash "$SELF/compose-down.sh" >/dev/null 2>&1 || true
sleep 3
if ss -tln | grep -q ":8890 "; then log "FAIL: :8890 仍被占用,拒绝激活"; exit 1; fi
log "starting DS41-1017 stack via docker compose(变体: ${ABLIT:+ablit}${ABLIT:-stock};checkpoint+Engram 需已就位,首次加载 ~数分钟)"
bash "$SELF/compose-up.sh"; rc=$?
(( rc == 0 )) || { log "FAIL: compose-up 异常退出 rc=$rc"; exit 1; }
_img=$(docker inspect --format "{{.Id}}" tensorfold-dsv41:exl3-tp2-8a98ae503d85 2>/dev/null | cut -c8-15)
printf "profile=20261111-tf-ds41-1017\nvariant=%s\npath=%s\nimage=tensorfold-dsv41:exl3-tp2-8a98ae503d85 sha256:%s\nrecipe=c7f2b85 (dsv41 zig @ fbbc971, CONTEXT=524288, PARALLEL=4, compose)\nweights=Mia-AiLab/DeepSeek-V4.1-Flash-1017-EXL3-EAQ-v1-2.9-bpw@45ee5d0f + engram deepseek-ai/DeepSeek-V4.1-Flash-1017@1bae0e10%s\nactivated=%s\nboot_id=%s\n" "${ABLIT:+ablit}${ABLIT:-stock}" "$SELF" "$_img" "$( [[ "${ABLIT:-0}" == 1 ]] && echo " + overlay drowzeys/keys-...-Abliterated@0bdc2036" )" "$(date "+%F %T")" "$(cat /proc/sys/kernel/random/boot_id)" > "$LLM/ACTIVE"
log "activated on :8890 (DS-V4.1-Flash-1017 ${ABLIT:+ABLIT }EXL3 2.9bpw, thinking 默认开, docker compose 启动)"
