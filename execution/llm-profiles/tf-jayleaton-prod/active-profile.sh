#!/usr/bin/env bash
# 互斥激活 tf-jayleaton-prod(现网 TensorFold 栈):停全部其他 LLM 栈 → serve.sh start → 校验 :8890 → 记 ACTIVE
set -uo pipefail
LLM="$HOME/project/LLM"; JAY="$HOME/project/glm53-tensorfold-spark"; MIA="$HOME/project/glm53-miaai-tf"
log(){ echo "[profile:tf-jayleaton-prod] $*"; }
log "stopping all other LLM stacks"
bash "$LLM/bin/llm-common.sh" llm_stop_all >/dev/null 2>&1 || true
"$JAY/scripts/serve.sh" stop >/dev/null 2>&1 || true
"$MIA/stop.sh" >/dev/null 2>&1 || true
bash "$HOME/project/LLM/profiles/20261006-tf-miaai-v18/compose-down.sh" >/dev/null 2>&1 || true
bash "$HOME/project/LLM/profiles/20261009-tf-miaai-v110/compose-down.sh" >/dev/null 2>&1 || true
bash "$HOME/project/LLM/profiles/20261111-tf-ds41-1017/compose-down.sh" >/dev/null 2>&1 || true
sleep 3
if ss -tln | grep -q ":8890 "; then log "FAIL: :8890 仍被占用,拒绝激活"; exit 1; fi
log "freeing worker page cache via fadvise (no-root memory-gate fix 2026-10-02)"
ssh -o ConnectTimeout=8 admin@192.168.192.198 "python3 ~/.local/bin/fadvise-free.py" >/dev/null 2>&1 || log "warn: worker fadvise failed, continuing"
log "starting jayleaton stack (serve.sh start, prepared 热启动 ~40s)"
cd "$JAY" && scripts/serve.sh start
curl -sf http://127.0.0.1:8890/v1/models | grep -q "GLM-5.3" || { log "FAIL: :8890 无 GLM-5.3 模型"; exit 1; }
printf 'profile=tf-jayleaton-prod\npath=%s\nactivated=%s\nboot_id=%s\n' "$JAY" "$(date '+%F %T')" "$(cat /proc/sys/kernel/random/boot_id)" > "$LLM/ACTIVE"
log "activated on :8890 (jayleaton 栈, 生产配方)"
