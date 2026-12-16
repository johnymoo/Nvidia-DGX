# fulander GB10 双机固件、系统与软件对齐记录（2026-12-15）

状态：已完成并通过双机验收（`VERIFY: PASS`、`failed_units=0`）。原 `gb10` / `gb10-2` 未做任何改动。

## 1. 范围与主机

| 角色 | SSH 别名（Mac `~/.ssh/config`） | 原 hostname | 现 hostname | 管理网 IP | 机型 / 主板 |
| --- | --- | --- | --- | --- | --- |
| header | `fulander-gb10-header` | `spark-4d6d` | `fulander-gb10-header` | `192.168.88.200` (`enP7s7`) | XFUSION FusionXpark GB10 / `BC67MBSA` |
| worker | `fulander-gb10-worker` | `spark-0d8e` | `fulander-gb10-worker` | `192.168.88.177` (`enP7s7`) | XFUSION FusionXpark GB10 / `BC67MBSA` |

盘点时两台均为全新 DGX OS 桌面环境（2026-10-10 装机，12-15 首次配置），无业务容器、无自定义推理服务，磁盘余量约 1.7 TiB。

## 2. 固件（第一步）

| 组件 | GUID | 两台当前版本 | LVFS 最新版（2026-12-15 核对） | 结论 |
| --- | --- | --- | --- | --- |
| BIOS / SoC FW | `11f5dd1a-79c4-4641-b279-a30adee14d3e` | `0x05000003`（十进制 `83886083`，BIOS `01.53.05.01`，2026-07-30 build） | `0x5000003`（2026-08-31） | 已是最新，与 `gb10`/`gb10-2` 一致 |
| Embedded Controller | `ec628e4f-02be-435f-a35e-b66737888a59` | `0x0a000001`（`167772161`） | `0xa000001`（2026-08-31） | 已是最新 |
| USB-C PD | `00c187ee-c800-46e0-bfdd-e1c94d88e668` | `0x00000516`（`1302`） | `0x516`（2026-08-31） | 已是最新 |

- 未执行任何 capsule 刷写。NVIDIA 原厂机（FE）2026-09-28 固件（SoC `0x2009e0f` / EC `0x3000d07` / PD `0x519`，支持 512MB/Auto 动态显存预留）有硬件 ID `659d0635-…` 锁定，不能用于 xFusion（`dc37a46d-…`）。
- 两台 `MemTotal` 均为约 `121 GiB`（`127531948/127531952 kB`），与 `gb10` 一致（2GB 显示预留）。
- 本机 `fwupd` 初始元数据为空（32 字节 `metadata.xmlb`），导致 `fwupdmgr get-updates` 误报无可更新设备。已写入 `/etc/systemd/system/fwupd.service.d/99-fulander-proxy.conf`（`http_proxy`/`https_proxy=http://192.168.88.2:7890`）。
  - 实测 `fwupd 1.9.33` 拉取的是 `https://cdn.fwupd.org/downloads/firmware.xml.zst`（约 2 MB）；`192.168.88.2:7890` 当前上游节点对该文件仅约 120 KB/s，90s 内容易 `SSL connection timeout`；备用代理 `192.168.88.75:10808` 实测 4.1s 下完。已用 `88.75:10808` 一次性补齐两台 `/var/lib/fwupd/metadata/lvfs`，本机 `fwupdmgr get-updates` 现报 `Devices with the latest available firmware version ... No updates available`。

## 3. 系统与软件对照及变更（第二步）

| 项目 | 参考机 `gb10` / `gb10-2` | `fulander` 变更前 | `fulander` 变更后 | 说明 |
| --- | --- | --- | --- | --- |
| OS | Ubuntu 24.04.4 LTS arm64 | 同 | 同 | 未变 |
| DGX OS / OTA meta | `7.5.0` / `26.04.1` | `7.6.0` / `26.09.3` | `7.6.0` / `26.09.3`（保留） | 经用户确认保留 7.6.0 |
| 内核 | `6.17.0-1014-nvidia` | `7.0.0-1019-nvidia`（唯一内核，无回退） | **`6.17.0-1032-nvidia`**（默认启动，保留 `7.0.0-1019` 回退） | 规避 7.0.0-1019 双机 NCCL/RoCE `ibv_reg_mr_iova2` ENOMEM 回归 |
| NVIDIA 驱动 | `580.142` (`580-open`) | `580.178.04` (`580-open`) | `580.178.04`（未动） | `1032` 预编译模块精确依赖 `580.178.04` |
| `linux-tools` | 随 1014 安装 | 仅 7.0 版本 | 补装 `linux-tools-6.17.0-1032-nvidia` (`6.17.0-1032.32`) | 修复 `nv-cpu-governor.service` 因缺 `cpupower` 启动失败 |
| Docker / Compose | `29.2.1` / `v5.0.2` | `29.6.2` / `v5.2.0` | 保留 `29.6.2` / `v5.2.0` | 不降级 |
| containerd / Toolkit | `2.2.1` / `1.19.0-1` | `2.2.5` / `1.20.0-1` | 保留 | 未动 |
| Docker `daemon.json` | `json-file` 50m×10 + `runtimes.nvidia` | 文件不存在（默认 `runc` + CDI） | 写入 `log-driver=json-file`、`log-opts 50m×10`、`runtimes.nvidia` (`nvidia-container-runtime`)，默认 runtime 仍为 `runc` | 不复制 `gb10` 的 registry-mirrors |
| 用户 docker 组 | 已加入 | `fulander` 不在 docker 组 | 已 `usermod -aG docker fulander` | 重新登录生效 |
| RDMA 用户态 | `50.0-2ubuntu0.2` | `50.0-2build2` | 全套 11 个包升至 `50.0-2ubuntu0.2` | 零删除 |
| Ubuntu apt 源 | 清华 TUNA | `ports.ubuntu.com` 直连（实测 57–62 KB/s） | 切换为清华 TUNA（实测 8.9 MB/s） | `/etc/apt/sources.list.d/ubuntu.sources` |
| memlock | 用户 `unlimited` | 用户 `unlimited` | 用户 `unlimited` | root/PID1 均为约 15.2 GiB，与 `gb10` 一致 |
| CPU governor / THP | `performance` / `madvise` | `performance` / `madvise` | 同（20 个 CPU 策略全部 `performance`） | `nv-cpu-governor.service` 为 `Type=idle`，执行成功后回到 `inactive` 属正常 |
| Swap | head 无；worker 16G 未用 | 两台均 `/swap.img` 16G（0B 使用） | 保持不变 | 后续基准测试监控 `pswpin/pswpout` |

### 关键决策依据

1. **为什么选 `6.17.0-1032` 而不是 `6.17.0-1014`**：
   - Ubuntu `noble-updates` 中 `linux-modules-nvidia-580-open-6.17.0-1014-nvidia` (`6.17.0-1014.14+1`) 强制要求 `nvidia-kernel-common-580 (>= 580.142) (<= 580.142-1)`；而 `580.142` 已从当前 snapshot PPA 轮换下线，强装需降级约 30 个驱动/Docker 包。
   - `linux-modules-nvidia-580-open-6.17.0-1032-nvidia` (`6.17.0-1032.32+1`) 精确匹配两台已装的 `580.178.04`，3 个包（加 headers 共 9 个）全新安装、0 删除。
   - `6.17.0-1032` 是 `2026-09-26-nvidia-fw-multi-node-check.md` 中社区实证多机 NCCL/RoCE 正常的 6.17 最新版。
2. **内核防回跳**：
   - `/etc/default/grub.d/zz-fulander-kernel.cfg` 动态从 `/boot/grub/grub.cfg` 提取并写入：
     `GRUB_DEFAULT="Advanced options for DGX OS GNU/Linux>DGX OS GNU/Linux, with Linux 6.17.0-1032-nvidia"`，`GRUB_TIMEOUT=5`、`GRUB_TIMEOUT_STYLE=menu`、`GRUB_RECORDFAIL_TIMEOUT=30`。
   - `apt-mark hold` 锁定 5 个 7.0 HWE 元包与 8 个 6.17 内核/工具包，防止 `unattended-upgrades` 自动装回 7.0 并抢占默认启动项。

## 4. CX-7 高速互联与大文件传输（用户补充要求）

物理连线为非对称端口：**header 插在 `enp1s0f1np1`，worker 插在 `enp1s0f0np0`**（与 `gb10` 双端都用 `f0` 不同）。

| 节点 | CX-7 网口 / RDMA 设备 | Fabric IPv4 | MTU | RoCE v2 GID |
| --- | --- | --- | --- | --- |
| `fulander-gb10-header` | `enp1s0f1np1` / `rocep1s0f1` | `192.168.192.200/24` | 9000 | `GID[3] = ::ffff:192.168.192.200` |
| `fulander-gb10-worker` | `enp1s0f0np0` / `rocep1s0f0` | `192.168.192.177/24` | 9000 | `GID[3] = ::ffff:192.168.192.177` |

- NetworkManager 连接名均为 `fulander-gb10-cx7`：`ipv4.never-default=yes`（不产生默认路由，不影响管理网 `192.168.88.x`），**`ipv6.method=disabled`**。
  - 注意：若设为 `ipv6.method=link-local`，link-local IPv6 会占用 `GID[2]/[3]`，把 IPv4 RoCE v2 挤到 `GID[5]`，导致沿用 `gb10` 的 `NCCL_IB_GID_INDEX=3` 失效。禁用 IPv6 后 GID 布局与 `gb10` 完全一致。
- 双机 SSH 互访：各机生成独立 `~fulander/.ssh/id_ed25519`（私钥不出本机），公钥写入对端 `authorized_keys` 并用 `from="<对端 CX-7 IP>",no-agent-forwarding,no-X11-forwarding` 限定；`~fulander/.ssh/config` 将对方 hostname 解析到 CX-7 IP。
- **实测传输**：header 经 CX-7 向 worker `rsync` 249.3 MiB 内核 deb 包，耗时 **1.01s（247.8 MiB/s，约 2.08 Gbps）**，两端 SHA-256 一致（`8017e9fb…6664`）。
- 约定：后续模型权重、Docker 镜像、离线 deb 等大文件统一在 header 下载/构建，再通过 CX-7 `rsync`/`scp` 同步到 worker，不走 100Mb/1Gb 管理网重复下载。

## 5. sudo 授权现状与收敛（重要）

- 初始通过 `execution/install-fulander-maintenance-sudoers.sh` 安装了仅限 `/usr/local/sbin/fulander-gb10-maintenance` 固定子命令的 NOPASSWD 规则（`/etc/sudoers.d/fulander-gb10-maintenance`）。
- 应用户要求（后续还要安装 Docker、推理栈等软件），已通过 `execution/enable-fulander-setup-sudo.sh` 临时写入 `/etc/sudoers.d/99-fulander-setup-nopasswd`：`fulander ALL=(root) NOPASSWD: ALL`。
- **软件安装全部完成后必须收敛**：
  ```bash
  ssh -t fulander-gb10-worker 'sudo rm -f /etc/sudoers.d/99-fulander-setup-nopasswd && sudo visudo -c'
  ssh -t fulander-gb10-header 'sudo rm -f /etc/sudoers.d/99-fulander-setup-nopasswd && sudo visudo -c'
  ```
  收敛后仍保留限定子命令的 `fulander-gb10-maintenance` 可用。

## 6. 证据与回滚位置

- 双机基线快照：`/var/backups/fulander-gb10-maintenance/20261215T144602Z/`
- 最终快照：`fulander-gb10-worker:/var/backups/fulander-gb10-maintenance/20261215T154448Z/`、`fulander-gb10-header:/var/backups/fulander-gb10-maintenance/20261215T154449Z/`
- 内核回退：两台 `/boot` 均保留 `7.0.0-1019-nvidia`（GRUB 菜单 5 秒可选）；若 6.17 启动异常，在 GRUB `Advanced options for DGX OS GNU/Linux` 选择 `7.0.0-1019-nvidia` 即可回退。
- 运维手册：见 `planning/03-core/12-fulander-gb10-runbook.md`。

## 7. 补充：常用工具对齐与四机内存对照（2026-12-15 23:50）

### 工具对齐

参照 `gb10` 盘点后，`fulander` 两台原本已具备 `docker`（含 buildx `v0.35.0`）、`htop`、`tmux`、`rsync`、`jq`、`curl`、`git`、`perftest`、`build-essential`、`cmake`、`python3-pip`、`python3-venv`、`ethtool`、`net-tools`、`smartmontools`。本次补齐：

| 工具 | `gb10` | `fulander` 变更后 | 安装方式 |
| --- | --- | --- | --- |
| `nvtop` | snap `3.4.0`（`hardware-observe` / `system-observe` / `opengl` 已连接） | 两台均为 snap `3.4.0`（worker 原有 apt `3.0.2` 保留作兜底，与 `gb10` 一致） | `sudo snap install nvtop` + `snap connect` |
| `aria2` (`aria2c`) | `1.37.0` | `1.37.0+debian-1build3` | apt（TUNA） |
| `git-lfs` | `3.4.1` | `3.4.1-1ubuntu0.5` | apt（TUNA） |
| `uv` / `uvx` | `0.10.8` (`~/.local/bin/uv`) | `0.10.8` (`~fulander/.local/bin/uv`) | Astral 独立二进制（`UV_NO_MODIFY_PATH=1`；Ubuntu 24.04 系统 Python 受 PEP 668 保护，不用 `pip --user`） |

注：apt 安装后 `needrestart` 提示 `running 6.17.0-1032 vs expected 7.0.0-1019` 是其按 `/boot/vmlinuz` 符号链接版本号做的静态比较；GRUB 默认启动项仍为锁定的 `6.17.0-1032-nvidia`，无需重启。

### Docker GPU 冒烟测试

- 将 `gb10` 的 `python:3.11-slim`（150 MB）导入 header，再经 CX-7 `docker save | ssh ... docker load` 同步到 worker。
- 两台均通过：
  - `docker run --rm --gpus all python:3.11-slim nvidia-smi --query-gpu=name,driver_version --format=csv,noheader` → `NVIDIA GB10, 580.178.04`
  - `docker run --rm --runtime=nvidia -e NVIDIA_VISIBLE_DEVICES=all -e NVIDIA_DRIVER_CAPABILITIES=compute,utility python:3.11-slim nvidia-smi ...` → `NVIDIA GB10, 580.178.04`
- 与 `gb10` 行为完全一致：仅用 `--runtime=nvidia` 而不传 `NVIDIA_VISIBLE_DEVICES=all` 时，旧版钩子默认不注入 GPU 设备（`gb10` 同样报 `nvidia-smi: not found`）。

### 四机内存对照

| 节点 | 物理 DRAM 总量（内核启动） | `MemTotal` | `nvtop` 可见 GPU 统一内存 | 当前 `MemAvailable` | 说明 |
| --- | --- | --- | --- | --- | --- |
| `gb10` | `133,828,484 kB`（reserved `6,389,176 kB`） | `127,535,976 kB`（121.63 GiB） | `121.627 GiB`（2GB 显示预留） | `4,133,832 kB`（~3.94 GiB） | 正在跑生产 `dsv41-1017-exl3-tf` TP2 rank0 |
| `gb10-2` | `133,828,484 kB` | `127,535,980 kB`（121.63 GiB） | `121.627 GiB` | `5,901,828 kB`（~5.63 GiB） | 正在跑生产 TP2 rank1 |
| `fulander-gb10-header` | `133,828,484 kB`（reserved `6,390,108 kB`） | `127,535,336 kB`（121.63 GiB） | `121.627 GiB`（`nvtop` 实测 `0.000Gi/121.627Gi`） | `123,736,356 kB`（~118.01 GiB） | 空闲（仅桌面） |
| `fulander-gb10-worker` | `133,828,484 kB` | `127,535,336 kB`（121.63 GiB） | `121.627 GiB`（`nvtop` 实测 `0.000Gi/121.627Gi`） | `123,730,644 kB`（~117.99 GiB） | 空闲（仅桌面） |

**结论：硬件与固件层面的可用内存完全一致。** 四台物理内存总量、2GB 显示预留（xFusion 当前固件上限）、内核可用内存均相同（`gb10` 与 `fulander` 仅差 932 KB 内核自身预留）。当前 `free -h` 可用内存的差异（约 4–6 GiB vs 118 GiB）完全是因为 `gb10`/`gb10-2` 正在承载生产 TP2 推理负载，而 `fulander` 两台处于空闲状态。若后续要获取 0.5GB/Auto 显示预留（约多 1.5 GiB），需等待 xFusion 发布新 BIOS。
