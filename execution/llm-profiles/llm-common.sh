# Shared helpers for gb10 ~/project/LLM model profiles.
# Sourced by each profile's active-profile.sh. Guards:
#   - only ONE inference stack may run at a time (mutual exclusion)
#   - every activation records the profile into ACTIVE / ACTIVE_DIR
llm_stop_all() {
  set +e
  echo "[llm] stop: NVFP4/B12X stack (hardened stop, reaping-aware)"
  bash "$HOME/glm53-nvfp4-eval/stop-nvfp4.sh" 2>&1 | tail -2
  echo "[llm] stop: EXL3 GLM kit containers (head AND worker — 09-25 bug: worker side survived and starved NVFP4 NCCL init)"
  docker stop glm53-exl3-head glm53-exl3-worker >/dev/null 2>&1 && echo "[llm] exl3 head containers stopped" || echo "[llm] exl3 head containers not running"
  ssh -n -o ConnectTimeout=8 admin@192.168.192.198 "docker stop glm53-exl3-worker >/dev/null 2>&1" && echo "[llm] exl3 worker container stopped" || echo "[llm] exl3 worker container not running/ssh fail"
  echo "[llm] stop: dspark DS stack"
  if [ -x "$HOME/dspark-vision/stop-deepseek-v4-flash-dspark.sh" ]; then
    bash "$HOME/dspark-vision/stop-deepseek-v4-flash-dspark.sh" >/dev/null 2>&1 && echo "[llm] dspark stack stopped"
  else
    echo "[llm] dspark stop script not found, skipping"
  fi
  sleep 2
  local ports
  ports=$(ss -tln | awk '{print $4}' | grep -oE ':(8890|18888)$' | sort -u)
  if [ -n "$ports" ]; then
    echo "[llm] FATAL: inference ports still listening: $ports — aborting activation"
    return 1
  fi
  echo "[llm] all inference stacks stopped, ports 8890/18888 clear"
}

llm_record_active() {
  local dir=$1
  mkdir -p "$dir/results"
  {
    echo "profile=$(basename "$dir")"
    echo "path=$dir"
    echo "activated=$(date '+%Y-%m-%d %H:%M:%S %z')"
    echo "boot_id=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null | cut -c1-8)"
  } > "${LLM_ROOT:-$HOME/project/LLM}/ACTIVE"
  ln -sfn "$dir" "${LLM_ROOT:-$HOME/project/LLM}/ACTIVE_DIR"
  echo "[llm] ACTIVE -> $(basename "$dir")"
}

llm_status() {
  echo "=== ~/project/LLM status ==="
  if [ -f "$LLM_ROOT/ACTIVE" ]; then cat "$LLM_ROOT/ACTIVE"; else echo "ACTIVE: never activated"; fi
  echo "--- containers ---"
  docker ps --format '{{.Names}}\t{{.Status}}' | grep -E "vllm|glm53|dspark|deepseek" || echo "(no inference containers)"
  echo "--- ports ---"
  ss -tln | awk '{print $4}' | grep -E ':(8890|18888)$' || echo "(no inference ports listening)"
}
