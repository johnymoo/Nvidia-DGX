#!/usr/bin/env bash
# Interactive bootstrap: deploy root-owned fulander maintenance wrapper + scoped NOPASSWD sudoers.
# Usage: sudo ./install-fulander-maintenance-sudoers.sh ./fulander-maintenance.sh
set -euo pipefail
PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH

readonly EXPECTED_USER="fulander"
readonly TARGET="/usr/local/sbin/fulander-gb10-maintenance"
readonly SUDOERS="/etc/sudoers.d/fulander-gb10-maintenance"

[ "$(/usr/bin/id -u)" -eq 0 ] || { echo "ERROR: run via sudo." >&2; exit 77; }
host="$(/bin/hostname -s)"
case "$host" in
  spark-4d6d|spark-0d8e|fulander-gb10-header|fulander-gb10-worker) ;;
  *) echo "ERROR: refusing host $host." >&2; exit 65 ;;
esac
[ "${SUDO_USER:-}" = "$EXPECTED_USER" ] || { echo "ERROR: must be invoked by $EXPECTED_USER via sudo." >&2; exit 77; }
[ -t 0 ] && [ -w /dev/tty ] || { echo "ERROR: requires an interactive terminal." >&2; exit 77; }
target_uid="$(/usr/bin/id -u "$EXPECTED_USER")"
[ "${SUDO_UID:-}" = "$target_uid" ] || { echo "ERROR: sudo uid mismatch." >&2; exit 77; }

source=""
if [ -n "${1:-}" ] && [ -f "$1" ]; then
  source="$1"
elif [ -f "$(/usr/bin/dirname "$0")/fulander-maintenance.sh" ]; then
  source="$(/usr/bin/dirname "$0")/fulander-maintenance.sh"
else
  echo "ERROR: pass path to fulander-maintenance.sh as argument." >&2
  exit 66
fi
[ -f "$source" ] && [ ! -L "$source" ] || { echo "ERROR: invalid wrapper source." >&2; exit 66; }
for cmd in install mktemp mv visudo bash; do command -v "$cmd" >/dev/null || { echo "ERROR: missing $cmd" >&2; exit 69; }; done
/bin/bash -n "$source"

tmp_wrapper="$(/usr/bin/mktemp "${TARGET}.XXXXXX")"
tmp_sudoers="$(/usr/bin/mktemp "${SUDOERS}.XXXXXX")"
trap 'rm -f "$tmp_wrapper" "$tmp_sudoers"' EXIT
/usr/bin/install -o root -g root -m 0755 "$source" "$tmp_wrapper"

cat >"$tmp_sudoers" <<'EOF'
# Managed by install-fulander-maintenance-sudoers.sh. Do not edit by hand.
Cmnd_Alias FULANDER_GB10_MAINTENANCE = \
    /usr/local/sbin/fulander-gb10-maintenance check, \
    /usr/local/sbin/fulander-gb10-maintenance snapshot, \
    /usr/local/sbin/fulander-gb10-maintenance install-kernel, \
    /usr/local/sbin/fulander-gb10-maintenance pin-kernel, \
    /usr/local/sbin/fulander-gb10-maintenance apply-basic, \
    /usr/local/sbin/fulander-gb10-maintenance restart-docker, \
    /usr/local/sbin/fulander-gb10-maintenance set-hostname, \
    /usr/local/sbin/fulander-gb10-maintenance apt-use-tuna, \
    /usr/local/sbin/fulander-gb10-maintenance abort-download, \
    /usr/local/sbin/fulander-gb10-maintenance fwupd-use-proxy, \
    /usr/local/sbin/fulander-gb10-maintenance configure-fabric, \
    /usr/local/sbin/fulander-gb10-maintenance export-pubkey, \
    /usr/local/sbin/fulander-gb10-maintenance authorize-peer-key, \
    /usr/local/sbin/fulander-gb10-maintenance verify-fabric-ssh, \
    /usr/local/sbin/fulander-gb10-maintenance verify, \
    /usr/local/sbin/fulander-gb10-maintenance reboot-now
fulander ALL=(root) NOSETENV: NOPASSWD: FULANDER_GB10_MAINTENANCE
EOF
/usr/bin/chown root:root "$tmp_sudoers"
/usr/bin/chmod 0440 "$tmp_sudoers"
/usr/sbin/visudo -cf "$tmp_sudoers" >/dev/null

/usr/bin/install -d -o root -g root -m 0755 /usr/local/sbin /etc/sudoers.d
/usr/bin/mv -f "$tmp_wrapper" "$TARGET"
/usr/bin/chown root:root "$TARGET"
/usr/bin/chmod 0755 "$TARGET"
/usr/bin/mv -f "$tmp_sudoers" "$SUDOERS"
/usr/bin/chown root:root "$SUDOERS"
/usr/bin/chmod 0440 "$SUDOERS"
/usr/sbin/visudo -cf "$SUDOERS" >/dev/null
printf 'Installed %s and %s on %s for %s (uid %s).\n' "$TARGET" "$SUDOERS" "$host" "$EXPECTED_USER" "$target_uid"
