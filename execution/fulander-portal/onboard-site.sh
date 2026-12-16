#!/usr/bin/env bash
# Register fulander-gb10-header as a WireGuard site on vps-tencent-tokyo LLM-Portal.
# Reads PORTAL_TOKEN from the environment (never from argv or disk) and confirms
# the site with onboardd so LiteLLM deployments are created via the portal API.
# Idempotent: an existing wg0.conf with the same VPS peer is reused.
set -euo pipefail

PORTAL_BASE="${PORTAL_BASE:-https://private-llm.onlyservice.io}"
VPS_PUBKEY="${VPS_PUBKEY:-m55/so/r7ykOrn2arnsAfERqguEQmwJqCdeRdRB6UTQ=}"
VPS_ENDPOINT="${VPS_ENDPOINT:-43.167.173.46:51820}"
MODEL_PORT="${MODEL_PORT:-8890}"

log() { echo "[fulander-onboard] $*"; }
die() { echo "[fulander-onboard] ERROR: $*" >&2; exit 1; }

[[ "$(hostname)" == "fulander-gb10-header" ]] || die "must run on fulander-gb10-header"
command -v wg >/dev/null || die "wireguard-tools missing (apt-get install wireguard-tools)"
sudo -n true 2>/dev/null || die "passwordless sudo required for onboarding"

sudo -n install -d -m 0700 /etc/wireguard
if ! sudo -n test -s /etc/wireguard/wg0.key; then
  log "generating site WireGuard keypair (private key stays on this host)"
  sudo -n sh -c 'umask 077; wg genkey > /etc/wireguard/wg0.key; wg pubkey < /etc/wireguard/wg0.key > /etc/wireguard/wg0.pub'
fi
PUBKEY="$(sudo -n cat /etc/wireguard/wg0.pub)"

if sudo -n test -s /etc/wireguard/wg0.conf && sudo -n grep -q "$VPS_PUBKEY" /etc/wireguard/wg0.conf; then
  log "/etc/wireguard/wg0.conf already configured for this portal hub; reusing"
  WG_IP="$(sudo -n awk '/^Address[[:space:]]*=/ {print $3; exit}' /etc/wireguard/wg0.conf | cut -d/ -f1)"
  [[ -n "$WG_IP" ]] || die "could not read Address from existing wg0.conf"
else
  [[ -n "${PORTAL_TOKEN:-}" ]] || die "PORTAL_TOKEN is required for first-time registration"
  log "registering site public key with $PORTAL_BASE"
  REG="$(curl -fsS -m 20 -X POST "$PORTAL_BASE/onboard/register" \
    -H 'content-type: application/json' \
    --data-binary @- <<JSON
{"token":"$PORTAL_TOKEN","pubkey":"$PUBKEY"}
JSON
)" || die "onboard/register failed"
  WG_IP="$(printf '%s' "$REG" | python3 -c 'import json,sys; print(json.load(sys.stdin)["wg_ip"])')"
  log "assigned WireGuard IP: $WG_IP"

  sudo -n sh -c "umask 077; sed 's|<SITE_PRIVATE_KEY>|$(sudo -n cat /etc/wireguard/wg0.key)|' > /etc/wireguard/wg0.conf" <<EOF
[Interface]
PrivateKey = <SITE_PRIVATE_KEY>
Address = $WG_IP/24
MTU = 1280

[Peer]
PublicKey = $VPS_PUBKEY
Endpoint = $VPS_ENDPOINT
AllowedIPs = 10.77.0.0/24
PersistentKeepalive = 25
EOF
  sudo -n chmod 0600 /etc/wireguard/wg0.conf
fi

log "applying tunnel TCP/sysctl tuning (BBR, fq, 7.5MB buffers)"
sudo -n tee /etc/sysctl.d/99-private-llm-tunnel.conf >/dev/null <<'SYSCTL'
net.ipv4.tcp_congestion_control = bbr
net.core.default_qdisc = fq
net.core.rmem_max = 7500000
net.core.wmem_max = 7500000
SYSCTL
sudo -n sysctl --system >/dev/null

log "enabling wg-quick@wg0"
if systemctl is-active --quiet wg-quick@wg0; then
  sudo -n systemctl restart wg-quick@wg0
else
  sudo -n systemctl enable --now wg-quick@wg0
fi
sleep 2

log "self-check: ping portal hub 10.77.0.1"
PING=fail
if ping -c 3 -W 3 10.77.0.1 >/dev/null 2>&1; then PING=pass; fi
[[ "$PING" == pass ]] || die "ping 10.77.0.1 failed; check UDP $VPS_ENDPOINT reachability"

log "self-check: local model endpoint :$MODEL_PORT"
MODEL_CHECK=fail
if curl -sf -m 5 "http://127.0.0.1:$MODEL_PORT/v1/models" >/dev/null; then MODEL_CHECK=pass; fi
[[ "$MODEL_CHECK" == pass ]] || die "local :$MODEL_PORT/v1/models not healthy"

if [[ -n "${PORTAL_TOKEN:-}" ]]; then
  log "confirming registration with portal (creates LiteLLM deployments)"
  RESULT="$(curl -fsS -m 30 -X POST "$PORTAL_BASE/onboard/confirm" \
    -H 'content-type: application/json' \
    --data-binary @- <<JSON
{"token":"$PORTAL_TOKEN","ok":true,"results":{"ping":"$PING","model_port_$MODEL_PORT":"$MODEL_CHECK"}}
JSON
)" || die "onboard/confirm failed"
  printf '%s\n' "$RESULT" | python3 -c '
import json, sys
d = json.load(sys.stdin)
print("[fulander-onboard] confirm:", json.dumps({"registered": d.get("registered"), "status": d.get("status"), "models": [m.get("model") for m in d.get("models", [])], "errors": d.get("errors")}, ensure_ascii=False))
sys.exit(0 if d.get("registered") else 1)
'
fi

log "wireguard peer status:"
sudo -n wg show wg0 | sed -E 's/(private key:).*/\1 (hidden)/'
log "OK: site online at $WG_IP"
