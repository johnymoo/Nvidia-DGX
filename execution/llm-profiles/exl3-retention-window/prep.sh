#!/usr/bin/env bash
# EXL3 retention window — one-shot prep (run on the Mac; NON-DISRUPTIVE:
# touches neither the running NVFP4 stack nor any serving container).
# Does: fresh kit clone (#263+) -> gb10:~/glm53-exl3-kit263, image prefetch on
# both nodes, weight preflight, ~/project/LLM profile dir + gates script.
# Idempotent. After this, window-open = activate profile + run-gates.
set -euo pipefail
WS=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)/..   # workspace root
WS=$(cd "$WS" && pwd)
REPO=https://github.com/MiaAI-Lab/GLM-5.3-Flash-EXL3-2x-DGX-Sparks
SRC=/tmp/glm53-exl3-kit-src
IMG=ghcr.io/miaai-lab/glm-5.3-flash-2x-dgx-sparks:exl3-instanttensor
W=chriswang@gb10

echo "[1/6] fresh shallow clone (main)"
rm -rf "$SRC"; git clone --depth 1 "$REPO" "$SRC"
cd "$SRC" && echo "kit commit: $(git rev-parse --short HEAD)"

echo "[2/6] rsync kit -> gb10:~/glm53-exl3-kit263"
ssh $W 'mkdir -p ~/glm53-exl3-kit263'
rsync -a --delete --exclude .git "$SRC"/ "$W":glm53-exl3-kit263/

echo "[3/6] image prefetch (both nodes; ghcr direct, no proxy needed)"
ssh $W "docker pull $IMG" || echo "WARN: head image pull failed — retry at window-open"
ssh -n admin@192.168.192.198 "docker pull $IMG" || echo "WARN: worker image pull failed — retry at window-open"

echo "[4/6] weight preflight (EXL3 TR3-4bpw on both nodes)"
ssh $W 'find ~/.cache/vllm-glm53-flash ~/.cache/huggingface -path "*GLM-5.3-Flash-EXL3*" -name "*.safetensors" 2>/dev/null | wc -l'
ssh -n admin@192.168.192.198 'find ~/models/hf-nvfp4/hub ~/.cache -path "*GLM-5.3-Flash-EXL3*" -name "*.safetensors" 2>/dev/null | wc -l'

echo "[5/6] profile dir under ~/project/LLM"
TS=$(date +%Y%m%dT%H%M)
P=~/project/LLM/profiles/$TS-exl3-450k-retention
ssh $W "mkdir -p $P/files $P/results"
scp -q "$WS/execution/llm-profiles/exl3-retention-window/env-template" $W:$P/files/.env
scp -q "$WS/execution/llm-profiles/exl3-retention-window/active-profile-exl3.sh" $W:$P/active-profile.sh
scp -q "$WS/execution/llm-profiles/exl3-retention-window/run-gates.sh" $W:$P/run-gates.sh
scp -q "$WS/execution/glm53-eval/bench_agent_context.py" $W:$P/bench_agent_context.py
ssh $W "chmod +x $P/active-profile.sh $P/run-gates.sh"
echo "profile: $P"

echo "[6/6] done. WINDOW RUNBOOK:"
echo "  1) ssh gb10 'bash $P/active-profile.sh'        # mutual-exclusion stop of NVFP4 + EXL3 boot (~9-12 min)"
echo "  2) watch: grep -E 'GPU KV cache size|retention|Error|Traceback' /tmp/exl3-serve.log"
echo "  3) bash $P/run-gates.sh                        # Gate1 ladder / Gate2 acceptance / Gate3 boot"
echo "  4) rollback anytime: bash ~/project/LLM/profiles/*b3-adaptive-k/active-profile.sh"
