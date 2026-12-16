#!/usr/bin/env bash
# Temporary setup-phase NOPASSWD sudo grant for the fulander GB10 pair, requested by the user on 2026-12-15.
# Also updates the scoped fulander-gb10-maintenance wrapper to the latest version.
# Converge back after software installation completes:
#   sudo rm -f /etc/sudoers.d/99-fulander-setup-nopasswd && sudo visudo -c
set -euo pipefail
PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH

readonly EXPECTED_USER="fulander"
readonly SUDOERS="/etc/sudoers.d/99-fulander-setup-nopasswd"
readonly SCRIPT_DIR="$(cd "$(/usr/bin/dirname "$0")" && /bin/pwd -P)"

[ "$(/usr/bin/id -u)" -eq 0 ] || { echo "ERROR: run via sudo." >&2; exit 77; }
host="$(/bin/hostname -s)"
case "$host" in
  spark-4d6d|spark-0d8e|fulander-gb10-header|fulander-gb10-worker) ;;
  *) echo "ERROR: refusing host $host." >&2; exit 65 ;;
esac
[ "${SUDO_USER:-}" = "$EXPECTED_USER" ] || { echo "ERROR: must be invoked by $EXPECTED_USER via sudo." >&2; exit 77; }
[ -t 0 ] && [ -w /dev/tty ] || { echo "ERROR: requires an interactive terminal." >&2; exit 77; }

# 1) Install/update the scoped maintenance wrapper first (safe fallback once temporary grant is removed).
/bin/bash "$SCRIPT_DIR/install-fulander-maintenance-sudoers.sh" "$SCRIPT_DIR/fulander-maintenance.sh"

# 2) Install the temporary broad NOPASSWD rule for the software-installation phase.
tmp="$(/usr/bin/mktemp "${SUDOERS}.XXXXXX")"
trap 'rm -f "$tmp"' EXIT
cat >"$tmp" <<'EOF'
# Temporary setup-phase grant requested by the user on 2026-12-15.
# Converge after cluster software installation:
#   sudo rm -f /etc/sudoers.d/99-fulander-setup-nopasswd && sudo visudo -c
fulander ALL=(root) NOPASSWD: ALL
EOF
/usr/bin/chown root:root "$tmp"
/usr/bin/chmod 0440 "$tmp"
/usr/sbin/visudo -cf "$tmp" >/dev/null
/usr/bin/install -o root -g root -m 0440 "$tmp" "$SUDOERS"
/usr/sbin/visudo -c >/dev/null
printf 'Enabled temporary NOPASSWD sudo for %s on %s (remove %s to converge).\n' "$EXPECTED_USER" "$host" "$SUDOERS"
