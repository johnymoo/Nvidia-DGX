#!/usr/bin/env bash
# Install the portal metrics pipeline on fulander-gb10-header:
#   TensorFold :8890/metrics -> llm-metrics-adapter :8891 -> vmagent -> VPS VictoriaMetrics (10.77.0.1:8428)
# Idempotent; expects node-agent bundle files alongside this script.
set -euo pipefail

SRC="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
log() { echo "[fulander-node-agent] $*"; }
die() { echo "[fulander-node-agent] ERROR: $*" >&2; exit 1; }

[[ "$(hostname)" == "fulander-gb10-header" ]] || die "must run on fulander-gb10-header"
for f in adapter.py llm-metrics-adapter.service docker-compose.yml prometheus.yml .env.example; do
  [[ -f "$SRC/$f" ]] || die "missing $SRC/$f"
done

log "enabling user lingering so user services start at boot"
sudo -n loginctl enable-linger fulander

mkdir -p "$HOME/llm-metrics-adapter" "$HOME/.config/systemd/user" "$HOME/private-llm-node-agent"
install -m 0755 "$SRC/adapter.py" "$HOME/llm-metrics-adapter/adapter.py"
install -m 0644 "$SRC/llm-metrics-adapter.service" "$HOME/.config/systemd/user/llm-metrics-adapter.service"

systemctl --user daemon-reload
systemctl --user enable --now llm-metrics-adapter.service

install -m 0644 "$SRC/docker-compose.yml" "$HOME/private-llm-node-agent/docker-compose.yml"
install -m 0644 "$SRC/prometheus.yml" "$HOME/private-llm-node-agent/prometheus.yml"
if [[ ! -f "$HOME/private-llm-node-agent/.env" ]]; then
  install -m 0600 "$SRC/.env.example" "$HOME/private-llm-node-agent/.env"
fi

cd "$HOME/private-llm-node-agent"
ready=0
for _ in $(seq 1 20); do
  if curl -sf -m 3 http://127.0.0.1:8891/metrics >/dev/null; then ready=1; break; fi
  sleep 0.5
done
(( ready == 1 )) || die "llm-metrics-adapter did not become ready on :8891"
log "adapter ready on :8891"

log "starting vmagent and dcgm-exporter"
docker compose up -d
sleep 2
docker compose ps --format "table {{.Name}}\t{{.Status}}"
curl -sf -m 3 http://127.0.0.1:8429/metrics >/dev/null && log "vmagent self-metrics OK on :8429"
curl -sf -m 3 http://127.0.0.1:9400/metrics >/dev/null && log "dcgm-exporter OK on :9400"
awk '/^MemAvailable:/ {printf "[fulander-node-agent] MemAvailable: %.2f GiB\n", $2/1048576}' /proc/meminfo
