#!/usr/bin/env bash
# Disable SSH password / keyboard-interactive authentication on the fulander GB10 hosts.
# Keeps UsePAM=yes (required for pam_limits memlock & systemd sessions) and pubkey auth.
# Idempotent; validates with `sshd -t` before reloading ssh.service.
set -euo pipefail

CONF=/etc/ssh/sshd_config.d/10-key-only-auth.conf
log() { echo "[fulander-ssh-keyonly] $*"; }
die() { echo "[fulander-ssh-keyonly] ERROR: $*" >&2; exit 1; }

case "$(hostname)" in
  fulander-gb10-header|fulander-gb10-worker) ;;
  *) die "must run on fulander-gb10-header or fulander-gb10-worker" ;;
esac
[[ "${USER:-}" == "fulander" ]] || die "must run as fulander"
sudo -n true 2>/dev/null || die "passwordless sudo required"

AK="$HOME/.ssh/authorized_keys"
[[ -s "$AK" ]] || die "$AK missing or empty; refusing to lock out key auth"
grep -qE '^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp256)[[:space:]]+' "$AK" \
  || die "no valid public key found in $AK"

if [[ -f "$CONF" ]] && sudo -n cmp -s "$CONF" - <<'EOF'
# Managed by execution/fulander-disable-ssh-password.sh (2026-12-16)
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
PermitEmptyPasswords no
EOF
then
  log "$CONF already up to date"
else
  if [[ -f "$CONF" ]]; then
    sudo -n cp -a "$CONF" "$CONF.bak-$(date -u +%Y%m%dT%H%M%SZ)"
  fi
  log "writing $CONF"
  sudo -n tee "$CONF" >/dev/null <<'EOF'
# Managed by execution/fulander-disable-ssh-password.sh (2026-12-16)
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
PermitEmptyPasswords no
EOF
  sudo -n chown root:root "$CONF"
  sudo -n chmod 0644 "$CONF"
fi

log "validating sshd configuration"
if ! sudo -n sshd -t; then
  die "sshd -t failed; not reloading"
fi

eff=$(sudo -n sshd -T | grep -iE '^(passwordauthentication|kbdinteractiveauthentication|pubkeyauthentication|permitemptypasswords) ')
printf '%s\n' "$eff" | sed 's/^/[fulander-ssh-keyonly]   /'
printf '%s\n' "$eff" | grep -q '^passwordauthentication no$' || die "effective passwordauthentication is not no"
printf '%s\n' "$eff" | grep -q '^kbdinteractiveauthentication no$' || die "effective kbdinteractiveauthentication is not no"
printf '%s\n' "$eff" | grep -q '^pubkeyauthentication yes$' || die "effective pubkeyauthentication is not yes"

log "reloading ssh.service (existing sessions stay up)"
sudo -n systemctl reload ssh.service
systemctl is-active --quiet ssh.service || die "ssh.service not active after reload"
log "OK on $(hostname)"
