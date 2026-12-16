#!/usr/bin/env bash
# Root-owned maintenance target for the fulander GB10 pair (spark-4d6d / spark-0d8e).
# Installed by install-fulander-maintenance-sudoers.sh. Never handles passwords.
set -euo pipefail
PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH
LC_ALL=C
export LC_ALL

readonly EXPECTED_USER="fulander"
readonly TARGET_KERNEL="6.17.0-1032-nvidia"
readonly KERNEL_META_VERSION="6.17.0-1032.32"
readonly EXPECTED_DRIVER="580.178.04"
readonly EXPECTED_RDMA="50.0-2ubuntu0.2"
readonly DOCKER_CONFIG="/etc/docker/daemon.json"
readonly GRUB_DROPIN="/etc/default/grub.d/zz-fulander-kernel.cfg"
readonly BACKUP_ROOT="/var/backups/fulander-gb10-maintenance"
readonly TARGET_USER="fulander"

readonly -a KERNEL_PACKAGES=(
  "linux-nvidia-6.17=${KERNEL_META_VERSION}"
  "linux-headers-${TARGET_KERNEL}"
  "linux-tools-${TARGET_KERNEL}"
  "linux-modules-nvidia-580-open-${TARGET_KERNEL}"
)
readonly -a HWE_7_HOLD_PACKAGES=(
  linux-nvidia-hwe-24.04
  linux-image-nvidia-hwe-24.04
  linux-headers-nvidia-hwe-24.04
  linux-tools-nvidia-hwe-24.04
  linux-modules-nvidia-580-open-nvidia-hwe-24.04
)
readonly -a KERNEL_HOLD_PACKAGES=(
  linux-nvidia-6.17
  linux-image-nvidia-6.17
  linux-headers-nvidia-6.17
  "linux-image-${TARGET_KERNEL}"
  "linux-headers-${TARGET_KERNEL}"
  "linux-tools-${TARGET_KERNEL}"
  "linux-modules-${TARGET_KERNEL}"
  "linux-modules-nvidia-580-open-${TARGET_KERNEL}"
)
readonly -a RDMA_PACKAGES=(
  rdma-core
  libibverbs1
  ibverbs-providers
  ibverbs-utils
  libibmad5
  libibumad3
  libibverbs-dev
  librdmacm-dev
  librdmacm1t64
  rdmacm-utils
  srptools
)

usage() {
  cat >&2 <<'EOF'
Usage: fulander-gb10-maintenance {check|snapshot|install-kernel|pin-kernel|apply-basic|restart-docker|set-hostname|apt-use-tuna|abort-download|fwupd-use-proxy|configure-fabric|export-pubkey|authorize-peer-key|verify-fabric-ssh|verify|reboot-now}
EOF
}

[ "$#" -eq 1 ] || { usage; exit 64; }
case "$1" in
  check|snapshot|install-kernel|pin-kernel|apply-basic|restart-docker|set-hostname|apt-use-tuna|abort-download|fwupd-use-proxy|configure-fabric|export-pubkey|authorize-peer-key|verify-fabric-ssh|verify|reboot-now) action="$1" ;;
  *) usage; exit 64 ;;
esac

[ "$(/usr/bin/id -u)" -eq 0 ] || { echo "ERROR: root is required." >&2; exit 77; }
host="$(/bin/hostname -s)"
case "$host" in
  spark-4d6d|fulander-gb10-header)
    role="header"; target_hostname="fulander-gb10-header"
    FABRIC_IF="enp1s0f1np1"; FABRIC_CIDR="192.168.192.200/24"; FABRIC_PEER_IP="192.168.192.177"; PEER_HOSTNAME="fulander-gb10-worker" ;;
  spark-0d8e|fulander-gb10-worker)
    role="worker"; target_hostname="fulander-gb10-worker"
    FABRIC_IF="enp1s0f0np0"; FABRIC_CIDR="192.168.192.177/24"; FABRIC_PEER_IP="192.168.192.200"; PEER_HOSTNAME="fulander-gb10-header" ;;
  *) echo "ERROR: refusing unknown host '$host'." >&2; exit 65 ;;
esac
readonly FABRIC_CONNECTION="fulander-gb10-cx7"
readonly FWUPD_DROPIN="/etc/systemd/system/fwupd.service.d/99-fulander-proxy.conf"
readonly LAN_PROXY="http://192.168.88.2:7890"
target_uid="$(/usr/bin/id -u "$EXPECTED_USER" 2>/dev/null)" || { echo "ERROR: $EXPECTED_USER is absent." >&2; exit 65; }
[ "${SUDO_USER:-}" = "$EXPECTED_USER" ] && [ "${SUDO_UID:-}" = "$target_uid" ] || {
  echo "ERROR: only a $EXPECTED_USER sudo invocation is allowed." >&2; exit 77;
}

require() { command -v "$1" >/dev/null 2>&1 || { echo "ERROR: missing $1" >&2; exit 69; }; }
for cmd in apt-cache apt-get awk cat chown chmod cmp cp curl date dpkg-query find getent grep hostnamectl id install ip jq kill mkdir mktemp mv nmcli \
           nvidia-smi pgrep ping rdma rm runuser sed seq sleep sort ssh-keygen stat systemctl timeout tr uname update-grub usermod; do require "$cmd"; done

stamp() { /bin/date -u +%Y%m%dT%H%M%SZ; }
backup_dir() {
  local dir="$BACKUP_ROOT/$(stamp)"
  /bin/mkdir -p -m 0700 "$dir"
  printf '%s\n' "$dir"
}
pkg_version() {
  local status_line
  status_line="$(/usr/bin/dpkg-query -W -f='${db:Status-Status} ${Version}' "$1" 2>/dev/null)" || { printf 'not-installed'; return; }
  case "$status_line" in
    "installed "?*) printf '%s' "${status_line#installed }" ;;
    *) printf 'not-installed' ;;
  esac
}
candidate_version() { /usr/bin/apt-cache policy "$1" 2>/dev/null | /usr/bin/awk '/Candidate:/ { print $2; exit }'; }
docker_config_ok() {
  [ -f "$DOCKER_CONFIG" ] && /usr/bin/jq -e '
    ."log-driver" == "json-file" and
    ."log-opts"."max-size" == "50m" and
    ."log-opts"."max-file" == "10" and
    .runtimes.nvidia.path == "nvidia-container-runtime"
  ' "$DOCKER_CONFIG" >/dev/null
}
uefi_versions() {
  /usr/bin/fwupdmgr get-devices 2>/dev/null | /usr/bin/awk '
    /UEFI Device Firmware:/ { in_uefi=1; dev=""; ver=""; next }
    /^$/ { in_uefi=0; next }
    in_uefi && /Device ID:/ { dev=$NF }
    in_uefi && /Current version:/ { ver=$NF }
    in_uefi && /GUID:/ && dev ~ /^[0-9a-f]+$/ && ver ~ /^[0-9]+$/ { print dev " guid=" $NF " version=" ver; in_uefi=0 }
  ' || true
}

check() {
  printf 'host=%s role=%s\n' "$host" "$role"
  printf 'running_kernel=%s\n' "$(/usr/bin/uname -r)"
  printf 'installed_kernels=%s\n' "$(/bin/ls -1 /boot/vmlinuz-* 2>/dev/null | /usr/bin/sed 's|.*/vmlinuz-||' | /usr/bin/paste -sd, -)"
  printf 'nvidia_driver=%s\n' "$(/usr/bin/nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>/dev/null | /usr/bin/head -1)"
  printf 'memtotal_kb=%s swap=%s\n' "$(/usr/bin/awk '/^MemTotal:/ {print $2}' /proc/meminfo)" "$(/usr/sbin/swapon --show --noheadings 2>/dev/null | /usr/bin/wc -l | /usr/bin/tr -d ' ')"
  for p in dgx-release dgx-spark-ota-update-meta nvidia-driver-580-open nvidia-kernel-common-580 \
           "linux-image-${TARGET_KERNEL}" "linux-modules-nvidia-580-open-${TARGET_KERNEL}" \
           docker-ce docker-compose-plugin nvidia-container-toolkit rdma-core libibverbs1 ibverbs-providers; do
    printf '%s=%s candidate=%s\n' "$p" "$(pkg_version "$p")" "$(candidate_version "$p")"
  done
  printf 'apt_holds=%s\n' "$(/usr/bin/apt-mark showhold 2>/dev/null | /usr/bin/paste -sd, -)"
  printf 'docker_group=%s\n' "$(/usr/bin/id -nG "$TARGET_USER" | /usr/bin/tr ' ' '\n' | /usr/bin/grep -Fx docker || printf 'absent')"
  printf 'docker_config=%s\n' "$(docker_config_ok && printf aligned || printf pending)"
  if [ -f "$GRUB_DROPIN" ]; then
    printf 'grub_dropin=present\n'
    /bin/cat "$GRUB_DROPIN"
  else
    printf 'grub_dropin=absent\n'
  fi
  printf 'memlock_soft_hard=%s\n' "$(/usr/bin/prlimit --pid $$ --memlock --output SOFT,HARD --noheadings | /usr/bin/tr -s ' ' | /usr/bin/sed 's/^ //; s/ /,/g')"
  /usr/sbin/ip -br address
  /usr/bin/rdma link show 2>/dev/null || true
  uefi_versions
}

snapshot() {
  local backup
  backup="$(backup_dir)"
  /bin/cat /proc/version >"$backup/uname.txt"
  /usr/bin/uname -a >>"$backup/uname.txt"
  /usr/bin/dpkg-query -W -f='${Package}\t${Version}\n' >"$backup/dpkg-versions.tsv"
  /usr/bin/apt-mark showhold >"$backup/apt-holds.txt" || true
  /bin/mkdir -p "$backup/grub"
  /bin/cp -a /etc/default/grub /etc/default/grub.d "$backup/grub/" 2>/dev/null || true
  [ -f /boot/grub/grubenv ] && /bin/cp -a /boot/grub/grubenv "$backup/grub/" || true
  [ -f "$DOCKER_CONFIG" ] && /bin/cp -a "$DOCKER_CONFIG" "$backup/daemon.json" || /bin/touch "$backup/daemon.json.absent"
  /usr/bin/docker ps -a --no-trunc >"$backup/docker-ps.txt" 2>&1 || true
  if [ -n "$(/usr/bin/docker ps -aq 2>/dev/null)" ]; then
    /usr/bin/docker inspect $(/usr/bin/docker ps -aq) >"$backup/docker-inspect.json" 2>&1 || true
  fi
  /usr/bin/fwupdmgr get-devices >"$backup/fwupd-devices.txt" 2>&1 || true
  /usr/sbin/ip -br address >"$backup/ip-br.txt" 2>&1 || true
  /usr/bin/rdma link show >"$backup/rdma-link.txt" 2>&1 || true
  /bin/free -h >"$backup/free.txt" 2>&1 || true
  /usr/sbin/swapon --show >"$backup/swapon.txt" 2>&1 || true
  /usr/bin/systemctl --failed --no-legend >"$backup/systemd-failed.txt" 2>&1 || true
  printf 'SNAPSHOT: backup=%s\n' "$backup"
}

install_kernel() {
  local backup sim installed_driver
  backup="$(backup_dir)"
  sim="$backup/kernel-apt-simulate.txt"
  if [ -f "/boot/vmlinuz-$TARGET_KERNEL" ] && \
     [ "$(pkg_version "linux-modules-nvidia-580-open-$TARGET_KERNEL")" != "not-installed" ] && \
     [ "$(pkg_version "linux-tools-$TARGET_KERNEL")" != "not-installed" ]; then
    echo "INSTALL-KERNEL: $TARGET_KERNEL, 580-open modules, and linux-tools already installed."
    /bin/systemctl restart nv-cpu-governor.service 2>/dev/null || true
    return 0
  fi
  installed_driver="$(/usr/bin/dpkg-query -W -f='${Version}' nvidia-kernel-common-580)"
  case "$installed_driver" in
    "$EXPECTED_DRIVER"-*) ;;
    *) echo "ERROR: nvidia-kernel-common-580 is $installed_driver, expected $EXPECTED_DRIVER-*; aborting." >&2; exit 65 ;;
  esac
  # A previous hold on a not-yet-installed package creates a 'hold ok not-installed' selection; clear it first.
  /usr/bin/apt-mark unhold "linux-tools-${TARGET_KERNEL}" >/dev/null 2>&1 || true
  /usr/bin/apt-get -s --no-install-recommends install "${KERNEL_PACKAGES[@]}" >"$sim" 2>&1
  if /usr/bin/grep -q '^Remv ' "$sim"; then
    echo "ERROR: kernel simulation contains removals; evidence=$sim" >&2
    exit 65
  fi
  if /usr/bin/grep -E '^(Inst|Conf) nvidia-(kernel-common|driver|firmware)-580 ' "$sim" | /usr/bin/grep -v "($EXPECTED_DRIVER" ; then
    echo "ERROR: kernel simulation would change the 580.178.04 driver family; evidence=$sim" >&2
    exit 65
  fi
  DEBIAN_FRONTEND=noninteractive /usr/bin/apt-get install -y --no-install-recommends "${KERNEL_PACKAGES[@]}" >"$backup/kernel-apt-install.log" 2>&1 || {
    /bin/tail -40 "$backup/kernel-apt-install.log" >&2
    echo "ERROR: kernel install failed; evidence=$backup/kernel-apt-install.log" >&2
    exit 1
  }
  [ -f "/boot/vmlinuz-$TARGET_KERNEL" ] || { echo "ERROR: /boot/vmlinuz-$TARGET_KERNEL missing after install." >&2; exit 1; }
  /usr/bin/find "/lib/modules/$TARGET_KERNEL" -name 'nvidia.ko*' | /usr/bin/grep -q . || {
    echo "ERROR: nvidia.ko not found under /lib/modules/$TARGET_KERNEL." >&2; exit 1;
  }
  [ "$(pkg_version nvidia-kernel-common-580)" = "$installed_driver" ] || {
    echo "ERROR: nvidia-kernel-common-580 changed during kernel install." >&2; exit 1;
  }
  if /bin/systemctl list-unit-files nv-cpu-governor.service >/dev/null 2>&1; then
    /bin/systemctl restart nv-cpu-governor.service
    /bin/systemctl is-active --quiet nv-cpu-governor.service || {
      echo "ERROR: nv-cpu-governor.service still failed after installing linux-tools." >&2; exit 1;
    }
  fi
  printf 'INSTALL-KERNEL: %s installed with matching 580-open modules and linux-tools; driver=%s; backup=%s\n' "$TARGET_KERNEL" "$installed_driver" "$backup"
}

extract_grub_entry() {
  # Prints "<submenu>><menuentry>" for the non-recovery target kernel in grub.cfg.
  /usr/bin/awk -v kern="$TARGET_KERNEL" '
    /^submenu / {
      line=$0
      sub(/^submenu '\''/, "", line); sub(/'\''.*$/, "", line)
      submenu=line
    }
    /^[[:space:]]*menuentry / {
      line=$0
      sub(/^[[:space:]]*menuentry '\''/, "", line); sub(/'\''.*$/, "", line)
      if (line ~ /recovery/) next
      if (index(line, kern) > 0) { print submenu ">" line; found=1; exit }
    }
    END { if (!found) exit 1 }
  ' /boot/grub/grub.cfg
}

pin_kernel() {
  local backup entry tmp
  backup="$(backup_dir)"
  [ -f "/boot/vmlinuz-$TARGET_KERNEL" ] || { echo "ERROR: $TARGET_KERNEL is not installed." >&2; exit 65; }
  /usr/sbin/update-grub >"$backup/update-grub-initial.log" 2>&1
  [ -r /boot/grub/grub.cfg ] || { echo "ERROR: /boot/grub/grub.cfg unreadable." >&2; exit 1; }
  entry="$(extract_grub_entry)" || {
    echo "ERROR: could not find non-recovery GRUB entry for $TARGET_KERNEL in grub.cfg." >&2
    exit 1
  }
  /bin/cp -a /etc/default/grub "$backup/grub-default-before"
  [ -f "$GRUB_DROPIN" ] && /bin/cp -a "$GRUB_DROPIN" "$backup/grub-dropin-before" || /bin/touch "$backup/grub-dropin-absent"
  tmp="$(/usr/bin/mktemp "${GRUB_DROPIN}.XXXXXX")"
  {
    printf '# Managed by fulander-gb10-maintenance. Boots validated 6.17 kernel for multi-node RoCE.\n'
    printf 'GRUB_DEFAULT="%s"\n' "$entry"
    printf 'GRUB_TIMEOUT=5\n'
    printf 'GRUB_TIMEOUT_STYLE=menu\n'
    printf 'GRUB_RECORDFAIL_TIMEOUT=30\n'
  } >"$tmp"
  /usr/bin/chown root:root "$tmp"
  /usr/bin/chmod 0644 "$tmp"
  /bin/mv -f "$tmp" "$GRUB_DROPIN"
  /usr/sbin/update-grub >"$backup/update-grub-final.log" 2>&1
  # Verify the configured default resolves inside the generated grub.cfg.
  /usr/bin/grep -Fq "$TARGET_KERNEL" /boot/grub/grub.cfg || { echo "ERROR: target kernel absent from grub.cfg." >&2; exit 1; }
  /usr/bin/apt-mark hold "${HWE_7_HOLD_PACKAGES[@]}" "${KERNEL_HOLD_PACKAGES[@]}" >"$backup/apt-mark-hold.txt" 2>&1
  printf 'PIN-KERNEL: GRUB_DEFAULT="%s"; 7.0 HWE and 6.17 kernel packages held; backup=%s\n' "$entry" "$backup"
}

apply_basic() {
  local backup tmp sim
  backup="$(backup_dir)"
  tmp="$(/usr/bin/mktemp "${DOCKER_CONFIG}.fulander.XXXXXX")"
  trap '/bin/rm -f "${tmp:-}"' EXIT
  if [ -e "$DOCKER_CONFIG" ]; then
    /usr/bin/jq -e . "$DOCKER_CONFIG" >/dev/null || { echo "ERROR: invalid $DOCKER_CONFIG" >&2; exit 65; }
    /bin/cp --preserve=mode,ownership,timestamps "$DOCKER_CONFIG" "$backup/daemon.json"
    /usr/bin/jq --argjson log_opts '{"max-size":"50m","max-file":"10"}' \
      --argjson nvidia_rt '{"args":[],"path":"nvidia-container-runtime"}' \
      '. + {"log-driver":"json-file"} | .["log-opts"] = ((.["log-opts"] // {}) + $log_opts) | .runtimes = ((.runtimes // {}) + {"nvidia": $nvidia_rt})' \
      "$DOCKER_CONFIG" >"$tmp"
  else
    : >"$backup/daemon.json.absent"
    /usr/bin/jq -n \
      --argjson log_opts '{"max-size":"50m","max-file":"10"}' \
      --argjson nvidia_rt '{"args":[],"path":"nvidia-container-runtime"}' \
      '{"log-driver":"json-file","log-opts":$log_opts,"runtimes":{"nvidia":$nvidia_rt}}' >"$tmp"
  fi
  /usr/bin/jq -e . "$tmp" >/dev/null
  /usr/bin/dockerd --validate --config-file "$tmp" >/dev/null
  if [ -e "$DOCKER_CONFIG" ] && /usr/bin/cmp -s "$tmp" "$DOCKER_CONFIG"; then
    echo "APPLY-BASIC: Docker log rotation and nvidia runtime already configured."
  else
    /usr/bin/chown root:root "$tmp"
    /usr/bin/chmod 0644 "$tmp"
    /bin/mv -f "$tmp" "$DOCKER_CONFIG"
    echo "APPLY-BASIC: staged $DOCKER_CONFIG (50m x 10 + nvidia runtime); Docker not restarted yet."
  fi
  trap - EXIT

  if /usr/bin/id -nG "$TARGET_USER" | /usr/bin/tr ' ' '\n' | /usr/bin/grep -Fxq docker; then
    echo "APPLY-BASIC: $TARGET_USER already in docker group."
  else
    /usr/sbin/usermod -aG docker "$TARGET_USER"
    echo "APPLY-BASIC: added $TARGET_USER to docker group (re-login required)."
  fi

  local versioned=()
  local p
  for p in "${RDMA_PACKAGES[@]}"; do
    if [ "$(pkg_version "$p")" != "not-installed" ]; then
      versioned+=("${p}=${EXPECTED_RDMA}")
    fi
  done
  sim="$backup/rdma-apt-simulate.txt"
  /usr/bin/dpkg-query -W -f='${Package}\t${Version}\n' "${RDMA_PACKAGES[@]}" >"$backup/rdma-before.tsv" 2>/dev/null || true
  /usr/bin/apt-get -s --no-install-recommends --only-upgrade install "${versioned[@]}" >"$sim" 2>&1
  if /usr/bin/grep -q '^Remv ' "$sim"; then
    echo "ERROR: RDMA simulation contains removals; evidence=$sim" >&2
    exit 65
  fi
  DEBIAN_FRONTEND=noninteractive /usr/bin/apt-get install -y --no-install-recommends --only-upgrade "${versioned[@]}" >"$backup/rdma-apt-install.log" 2>&1 || {
    /bin/tail -30 "$backup/rdma-apt-install.log" >&2
    echo "ERROR: RDMA upgrade failed; evidence=$backup/rdma-apt-install.log" >&2
    exit 1
  }
  /usr/bin/dpkg-query -W -f='${Package}\t${Version}\n' "${RDMA_PACKAGES[@]}" >"$backup/rdma-after.tsv" 2>/dev/null || true
  printf 'APPLY-BASIC: rdma-core=%s; backup=%s\n' "$(pkg_version rdma-core)" "$backup"
}

restart_docker() {
  local backup before after
  backup="$(backup_dir)"
  [ ! -f "$DOCKER_CONFIG" ] || /usr/bin/dockerd --validate --config-file "$DOCKER_CONFIG" >/dev/null
  /usr/bin/docker ps --format '{{.Names}}' | /usr/bin/sort >"$backup/containers-before.txt"
  /bin/systemctl restart docker
  /bin/systemctl is-active --quiet docker || { echo "ERROR: docker failed to start." >&2; exit 1; }
  /usr/bin/docker info >"$backup/docker-info.txt" 2>&1
  /usr/bin/docker ps --format '{{.Names}}' | /usr/bin/sort >"$backup/containers-after.txt"
  if ! /usr/bin/cmp -s "$backup/containers-before.txt" "$backup/containers-after.txt"; then
    echo "ERROR: running container set changed across Docker restart; evidence=$backup" >&2
    exit 1
  fi
  /usr/bin/grep -i -A 4 'Runtimes' "$backup/docker-info.txt" || true
  printf 'RESTART-DOCKER: docker active (%s); backup=%s\n' "$(/usr/bin/docker version --format '{{.Server.Version}}')" "$backup"
}

verify() {
  local rc=0
  echo "=== POST-CHANGE VERIFY ($host / $role) ==="
  local running drv user_memlock failed_count
  running="$(/usr/bin/uname -r)"
  echo "kernel=$running"
  [ "$running" = "$TARGET_KERNEL" ] || { echo "FAIL: running kernel is not $TARGET_KERNEL" >&2; rc=1; }
  drv="$(/usr/bin/nvidia-smi --query-gpu=driver_version --format=csv,noheader | /usr/bin/head -1)"
  echo "driver=$drv"
  [ "$drv" = "$EXPECTED_DRIVER" ] || { echo "FAIL: driver mismatch" >&2; rc=1; }
  echo "linux_tools=$(pkg_version "linux-tools-$TARGET_KERNEL")"
  [ "$(pkg_version "linux-tools-$TARGET_KERNEL")" != "not-installed" ] || { echo "FAIL: linux-tools missing" >&2; rc=1; }
  echo "rdma_core=$(pkg_version rdma-core) libibverbs1=$(pkg_version libibverbs1) ibverbs-providers=$(pkg_version ibverbs-providers)"
  [ "$(pkg_version rdma-core)" = "$EXPECTED_RDMA" ] || { echo "FAIL: rdma-core mismatch" >&2; rc=1; }
  echo "docker=$(/usr/bin/docker version --format '{{.Server.Version}}') compose=$(/usr/bin/docker compose version --short 2>/dev/null || true)"
  echo "docker_runtimes=$(/usr/bin/docker info --format '{{json .Runtimes}}' | /usr/bin/jq -r 'keys | join(",")') default=$(/usr/bin/docker info --format '{{.DefaultRuntime}}')"
  /usr/bin/docker info --format '{{json .Runtimes}}' | /usr/bin/jq -e 'has("nvidia")' >/dev/null || { echo "FAIL: nvidia runtime missing" >&2; rc=1; }
  echo "user_groups=$(/usr/bin/id -nG "$TARGET_USER")"
  user_memlock="$(/usr/sbin/runuser -u "$TARGET_USER" -- /bin/bash -c 'ulimit -l')"
  echo "user_memlock=$user_memlock"
  [ "$user_memlock" = "unlimited" ] || { echo "FAIL: $TARGET_USER memlock is not unlimited" >&2; rc=1; }
  /bin/free -h
  /usr/sbin/swapon --show
  /usr/bin/rdma link show
  /usr/sbin/ip -4 -o address show dev "$FABRIC_IF" || true
  uefi_versions
  failed_count="$(/bin/systemctl --failed --no-legend | /usr/bin/wc -l | /usr/bin/tr -d ' ')"
  echo "failed_units=$failed_count"
  /bin/systemctl --failed --no-legend || true
  [ "$failed_count" = "0" ] || { echo "FAIL: systemd has failed units" >&2; rc=1; }
  [ "$rc" -eq 0 ] && echo "VERIFY: PASS" || echo "VERIFY: FAIL" >&2
  return "$rc"
}

abort_download() {
  /usr/bin/pgrep -x dpkg >/dev/null && { echo "REFUSED: dpkg is active; never interrupt unpack/configure." >&2; exit 77; }
  local pid found=0 i
  for pid in $(/usr/bin/pgrep -x apt-get || true); do
    /usr/bin/pgrep -P "$pid" -f '/usr/lib/apt/methods/https?' >/dev/null || continue
    /bin/cat "/proc/$pid/cmdline" | /usr/bin/tr '\0' ' ' | /usr/bin/grep -q ' install ' || continue
    found=1
    echo "ABORT-DOWNLOAD: sending SIGINT to downloading apt-get pid=$pid"
    /bin/kill -INT "$pid"
    for i in $(/usr/bin/seq 1 20); do
      /usr/bin/pgrep -x dpkg >/dev/null && { echo "NOTE: dpkg started; leaving dpkg untouched."; return 0; }
      /bin/kill -0 "$pid" 2>/dev/null || break
      /bin/sleep 1
    done
  done
  /usr/bin/pgrep -x dpkg >/dev/null && { echo "REFUSED: dpkg became active." >&2; exit 77; }
  /usr/bin/pgrep -x apt-get >/dev/null && { echo "ERROR: apt-get still running after SIGINT." >&2; exit 1; }
  [ "$found" -eq 1 ] && echo "ABORT-DOWNLOAD: download-phase apt-get stopped cleanly." || echo "ABORT-DOWNLOAD: no active apt download."
}

validate_ubuntu_deb822() {
  /usr/bin/awk '
    function finish() {
      if (!in_stanza) return
      if (!("Types" in field) || !("URIs" in field) || !("Suites" in field)) bad = 1
      delete field
      in_stanza = 0
    }
    /^[[:space:]]*#/ { next }
    /^[[:space:]]*$/ { finish(); next }
    /^[A-Za-z0-9][A-Za-z0-9-]*:[[:space:]]*/ {
      split($0, parts, ":")
      field[parts[1]] = 1
      in_stanza = 1
      next
    }
    /^[[:space:]]+/ { if (!in_stanza) bad = 1; next }
    { bad = 1 }
    END { finish(); exit bad }
  ' "$1"
}

apt_use_tuna() {
  local src="/etc/apt/sources.list.d/ubuntu.sources"
  local old_uri="http://ports.ubuntu.com/ubuntu-ports/"
  local new_uri="https://mirrors.tuna.tsinghua.edu.cn/ubuntu-ports/"
  local backup tmp
  /usr/bin/pgrep -x apt-get >/dev/null && { echo "REFUSED: apt-get is running." >&2; exit 77; }
  /usr/bin/pgrep -x dpkg >/dev/null && { echo "REFUSED: dpkg is running." >&2; exit 77; }
  [ -f "$src" ] && [ ! -L "$src" ] || { echo "ERROR: missing regular $src" >&2; exit 65; }
  backup="$(backup_dir)"
  /bin/cp --preserve=mode,ownership,timestamps "$src" "$backup/ubuntu.sources-before"
  if ! /usr/bin/grep -Fq "$old_uri" "$src"; then
    echo "APT-USE-TUNA: Ubuntu Ports URI already replaced."
  else
    tmp="$(/usr/bin/mktemp "${src}.fulander.XXXXXX")"
    /usr/bin/sed "s|$old_uri|$new_uri|g" "$src" >"$tmp"
    validate_ubuntu_deb822 "$tmp" || { /bin/rm -f "$tmp"; echo "ERROR: invalid staged deb822." >&2; exit 65; }
    /bin/chown --reference="$src" "$tmp"
    /bin/chmod --reference="$src" "$tmp"
    /bin/mv -f "$tmp" "$src"
  fi
  /usr/bin/timeout --foreground 120 /usr/bin/apt-get update -o Acquire::Retries=2 >"$backup/apt-update.log" 2>&1 || {
    /bin/tail -20 "$backup/apt-update.log" >&2
    echo "ERROR: apt-get update failed; evidence=$backup/apt-update.log" >&2
    exit 1
  }
  printf 'APT-USE-TUNA: Ubuntu base source is TUNA; indexes refreshed; backup=%s\n' "$backup"
}

set_hostname() {
  local backup tmp
  backup="$(backup_dir)"
  /bin/cp -a /etc/hostname "$backup/hostname-before"
  /bin/cp -a /etc/hosts "$backup/hosts-before"
  if [ "$host" = "$target_hostname" ]; then
    echo "SET-HOSTNAME: hostname is already $target_hostname."
  else
    /usr/bin/hostnamectl set-hostname "$target_hostname"
    tmp="$(/usr/bin/mktemp /etc/hosts.fulander.XXXXXX)"
    /usr/bin/awk -v old1="spark-4d6d" -v old2="spark-0d8e" -v new="$target_hostname" '
      /^[[:space:]]*127\.0\.1\.1([[:space:]]|$)/ {
        if (!done) { print "127.0.1.1\t" new; done=1 }
        next
      }
      {
        for (i=2; i<=NF; i++) if ($i == old1 || $i == old2) next
        print
      }
      END { if (!done) print "127.0.1.1\t" new }
    ' /etc/hosts >"$tmp"
    /usr/bin/chown --reference=/etc/hosts "$tmp"
    /usr/bin/chmod --reference=/etc/hosts "$tmp"
    /bin/mv -f "$tmp" /etc/hosts
    printf 'SET-HOSTNAME: %s -> %s; backup=%s\n' "$host" "$target_hostname" "$backup"
  fi
  [ "$(/bin/hostname -s)" = "$target_hostname" ] || { echo "ERROR: hostname mismatch after set-hostname." >&2; exit 1; }
  /usr/bin/getent hosts "$target_hostname" >/dev/null || { echo "ERROR: $target_hostname does not resolve in /etc/hosts." >&2; exit 1; }
  /usr/bin/getent hosts "$target_hostname"
}

fwupd_use_proxy() {
  local backup tmp
  backup="$(backup_dir)"
  /bin/mkdir -p -m 0755 /etc/systemd/system/fwupd.service.d
  [ -f "$FWUPD_DROPIN" ] && /bin/cp -a "$FWUPD_DROPIN" "$backup/fwupd-proxy-before" || /bin/touch "$backup/fwupd-proxy-absent"
  tmp="$(/usr/bin/mktemp "${FWUPD_DROPIN}.XXXXXX")"
  {
    printf '[Service]\n'
    printf 'Environment=http_proxy=%s\n' "$LAN_PROXY"
    printf 'Environment=https_proxy=%s\n' "$LAN_PROXY"
  } >"$tmp"
  /usr/bin/chown root:root "$tmp"
  /usr/bin/chmod 0644 "$tmp"
  /bin/mv -f "$tmp" "$FWUPD_DROPIN"
  /bin/systemctl daemon-reload
  /bin/systemctl restart fwupd.service
  /usr/bin/timeout --foreground 240 /usr/bin/fwupdmgr refresh --force >"$backup/fwupd-refresh.log" 2>&1 || {
    /bin/tail -15 "$backup/fwupd-refresh.log" >&2
    echo "WARNING: fwupdmgr refresh failed; evidence=$backup/fwupd-refresh.log" >&2
  }
  /usr/bin/fwupdmgr get-updates >"$backup/fwupd-updates.txt" 2>&1 || true
  /bin/cat "$backup/fwupd-updates.txt"
  uefi_versions
  printf 'FWUPD-USE-PROXY: proxy configured and metadata refreshed; backup=%s\n' "$backup"
}

configure_fabric() {
  local backup rdma_state
  [ -d "/sys/class/net/$FABRIC_IF" ] || { echo "ERROR: missing $FABRIC_IF" >&2; exit 65; }
  [ "$(/bin/cat "/sys/class/net/$FABRIC_IF/carrier" 2>/dev/null || printf 0)" = "1" ] || {
    echo "ERROR: $FABRIC_IF has no carrier; refusing fabric change." >&2; exit 2;
  }
  /bin/systemctl is-active --quiet NetworkManager || { echo "ERROR: NetworkManager inactive." >&2; exit 69; }
  backup="$(backup_dir)"
  /usr/bin/nmcli connection show >"$backup/nm-connections-before.txt"
  if /usr/bin/nmcli -g NAME connection show | /usr/bin/grep -Fxq "$FABRIC_CONNECTION"; then
    /usr/bin/nmcli connection modify "$FABRIC_CONNECTION" connection.interface-name "$FABRIC_IF" \
      ipv4.method manual ipv4.addresses "$FABRIC_CIDR" ipv4.never-default yes \
      ipv6.method disabled ethernet.mtu 9000 connection.autoconnect yes
  else
    /usr/bin/nmcli connection add type ethernet ifname "$FABRIC_IF" con-name "$FABRIC_CONNECTION" \
      ipv4.method manual ipv4.addresses "$FABRIC_CIDR" ipv4.never-default yes \
      ipv6.method disabled ethernet.mtu 9000 connection.autoconnect yes
  fi
  /usr/bin/nmcli connection up "$FABRIC_CONNECTION" >"$backup/nm-up.log" 2>&1 || {
    /bin/cat "$backup/nm-up.log" >&2; exit 1;
  }
  /usr/sbin/ip -4 -o address show dev "$FABRIC_IF" | /usr/bin/grep -Fq " $FABRIC_CIDR " || { echo "ERROR: fabric IP not applied." >&2; exit 1; }
  [ "$(/bin/cat "/sys/class/net/$FABRIC_IF/mtu")" = "9000" ] || { echo "ERROR: fabric MTU is not 9000." >&2; exit 1; }
  if /usr/sbin/ip -4 route show default dev "$FABRIC_IF" | /usr/bin/grep -q .; then
    echo "ERROR: unexpected default route on $FABRIC_IF." >&2; exit 1;
  fi
  rdma_state="$(/usr/bin/rdma link show | /usr/bin/grep -F "netdev $FABRIC_IF " || true)"
  printf '%s\n' "$rdma_state" | /usr/bin/grep -Fq 'state ACTIVE' || { echo "ERROR: RDMA not ACTIVE on $FABRIC_IF." >&2; exit 1; }
  printf '%s\n' "$rdma_state" | /usr/bin/grep -Fq 'physical_state LINK_UP' || { echo "ERROR: RDMA link not UP on $FABRIC_IF." >&2; exit 1; }
  /usr/bin/ping -c 3 -W 2 "$FABRIC_PEER_IP" >"$backup/fabric-ping.txt" 2>&1 || {
    /bin/cat "$backup/fabric-ping.txt" >&2
    echo "ERROR: fabric peer $FABRIC_PEER_IP unreachable." >&2; exit 1;
  }
  printf 'CONFIGURE-FABRIC: %s %s MTU=9000 peer=%s reachable; backup=%s\n' "$FABRIC_IF" "$FABRIC_CIDR" "$FABRIC_PEER_IP" "$backup"
}

upsert_marked_block() {
  # $1=file $2=begin-marker $3=end-marker $4=content-file $5=owner $6=mode
  local target="$1" begin="$2" end="$3" content="$4" owner="$5" mode="$6" tmp
  tmp="$(/usr/bin/mktemp "${target}.XXXXXX")"
  if [ -f "$target" ]; then
    /usr/bin/awk -v b="$begin" -v e="$end" '
      $0 == b { skip=1; next }
      $0 == e { skip=0; next }
      !skip { print }
    ' "$target" >"$tmp"
  else
    : >"$tmp"
  fi
  if [ -s "$tmp" ] && [ "$(/usr/bin/tail -c 1 "$tmp" | /usr/bin/wc -l | /usr/bin/tr -d ' ')" = "0" ]; then
    printf '\n' >>"$tmp"
  fi
  {
    printf '%s\n' "$begin"
    /bin/cat "$content"
    printf '%s\n' "$end"
  } >>"$tmp"
  /usr/bin/chown "$owner:$owner" "$tmp"
  /usr/bin/chmod "$mode" "$tmp"
  /bin/mv -f "$tmp" "$target"
}

export_pubkey() {
  local home_dir block_tmp
  home_dir="$(/usr/bin/getent passwd "$TARGET_USER" | /usr/bin/awk -F: '{print $6}')"
  [ -d "$home_dir" ] || { echo "ERROR: missing home $home_dir" >&2; exit 65; }
  /usr/bin/install -d -o "$TARGET_USER" -g "$TARGET_USER" -m 0700 "$home_dir/.ssh"
  if [ ! -f "$home_dir/.ssh/id_ed25519" ]; then
    /usr/sbin/runuser -u "$TARGET_USER" -- /usr/bin/ssh-keygen -q -t ed25519 -N "" -C "fulander@$target_hostname" -f "$home_dir/.ssh/id_ed25519"
  fi
  [ -f "$home_dir/.ssh/authorized_keys" ] || /usr/bin/install -o "$TARGET_USER" -g "$TARGET_USER" -m 0600 /dev/null "$home_dir/.ssh/authorized_keys"
  block_tmp="$(/usr/bin/mktemp)"
  {
    printf 'Host %s\n' "$PEER_HOSTNAME"
    printf '    HostName %s\n' "$FABRIC_PEER_IP"
    printf '    User %s\n' "$TARGET_USER"
    printf '    IdentityFile ~/.ssh/id_ed25519\n'
    printf '    IdentitiesOnly yes\n'
    printf '    StrictHostKeyChecking accept-new\n'
  } >"$block_tmp"
  upsert_marked_block "$home_dir/.ssh/config" "# >>> fulander-gb10-cx7 >>>" "# <<< fulander-gb10-cx7 <<<" "$block_tmp" "$TARGET_USER" 0600
  /bin/rm -f "$block_tmp"
  /bin/cat "$home_dir/.ssh/id_ed25519.pub"
}

authorize_peer_key() {
  local home_dir pubkey block_tmp
  home_dir="$(/usr/bin/getent passwd "$TARGET_USER" | /usr/bin/awk -F: '{print $6}')"
  IFS= read -r pubkey || true
  case "$pubkey" in
    ssh-ed25519\ *) ;;
    *) echo "ERROR: expected an ssh-ed25519 public key on stdin." >&2; exit 64 ;;
  esac
  [ "${#pubkey}" -lt 1024 ] || { echo "ERROR: public key too long." >&2; exit 64; }
  /usr/bin/install -d -o "$TARGET_USER" -g "$TARGET_USER" -m 0700 "$home_dir/.ssh"
  [ -f "$home_dir/.ssh/authorized_keys" ] || /usr/bin/install -o "$TARGET_USER" -g "$TARGET_USER" -m 0600 /dev/null "$home_dir/.ssh/authorized_keys"
  block_tmp="$(/usr/bin/mktemp)"
  printf 'from="%s",no-agent-forwarding,no-X11-forwarding %s\n' "$FABRIC_PEER_IP" "$pubkey" >"$block_tmp"
  upsert_marked_block "$home_dir/.ssh/authorized_keys" "# >>> fulander-gb10-cx7-peer >>>" "# <<< fulander-gb10-cx7-peer <<<" "$block_tmp" "$TARGET_USER" 0600
  /bin/rm -f "$block_tmp"
  echo "AUTHORIZE-PEER-KEY: authorized peer CX-7 key from $FABRIC_PEER_IP on $target_hostname."
}

verify_fabric_ssh() {
  /usr/sbin/runuser -u "$TARGET_USER" -- /usr/bin/ssh -o BatchMode=yes -o ConnectTimeout=5 "$PEER_HOSTNAME" \
    "/bin/echo fabric-ssh-ok target=\$(/bin/hostname -s)"
}

reboot_now() {
  echo "REBOOT: syncing and rebooting $host ($role) in 2 seconds..."
  /bin/sync
  /usr/bin/systemd-run --on-active=2 --unit="fulander-reboot-$(stamp)" /bin/systemctl reboot >/dev/null 2>&1 || {
    /bin/sleep 2
    /bin/systemctl reboot
  }
  echo "REBOOT: scheduled."
}

case "$action" in
  check) check ;;
  snapshot) snapshot ;;
  install-kernel) install_kernel ;;
  pin-kernel) pin_kernel ;;
  apply-basic) apply_basic ;;
  restart-docker) restart_docker ;;
  set-hostname) set_hostname ;;
  apt-use-tuna) apt_use_tuna ;;
  abort-download) abort_download ;;
  fwupd-use-proxy) fwupd_use_proxy ;;
  configure-fabric) configure_fabric ;;
  export-pubkey) export_pubkey ;;
  authorize-peer-key) authorize_peer_key ;;
  verify-fabric-ssh) verify_fabric_ssh ;;
  verify) verify ;;
  reboot-now) reboot_now ;;
esac
