# fulander GB10 双机运维手册（2026-12-15）

状态：主机固件、OS、内核/驱动、RDMA、Docker 与 CX-7 互联已对齐并验收通过（`VERIFY: PASS`、`failed_units=0`）。2026-12-16 已运行 DeepSeek-V4.1-Flash-1214 TP2（`:8890`），并作为站点 `fulander-head`（WG `10.77.0.17`）接入 `vps-tencent-tokyo` LLM-Portal（对外模型名 `FA-DeepSeek-V4.1-Flash-1214`）。

## 1. 拓扑与固定标识

| 角色 | SSH 别名（Mac） | hostname | 管理网 (`enP7s7`) | CX-7 网口 / RDMA | CX-7 IPv4 (MTU 9000) | RoCE v2 GID |
| --- | --- | --- | --- | --- | --- | --- |
| header | `fulander-gb10-header` | `fulander-gb10-header` | `192.168.88.200` | `enp1s0f1np1` / `rocep1s0f1` | `192.168.192.200/24` | `GID[3]` (`::ffff:192.168.192.200`) |
| worker | `fulander-gb10-worker` | `fulander-gb10-worker` | `192.168.88.177` | `enp1s0f0np0` / `rocep1s0f0` | `192.168.192.177/24` | `GID[3]` (`::ffff:192.168.192.177`) |

注意：CX-7 物理连线两端网口不对称（header 用 `f1`，worker 用 `f0`），配置 NCCL / RDMA 时按上表选择设备，不要照搬 `gb10` 的双 `f0` 假设。`GID[3]` 与 `gb10` 一致指向 IPv4 RoCE v2，NCCL 可使用 `NCCL_IB_GID_INDEX=3`。

## 2. 已对齐的软件基线

- 固件：xFusion BIOS `01.53.05.01`、SoC `0x05000003`、EC `0x0a000001`、USB-PD `0x516`（LVFS 最新，`fwupdmgr get-updates` 无更新）。
- OS：Ubuntu 24.04.4 LTS arm64，DGX OS `7.6.0`（`dgx-spark-ota-update-meta 26.09.3`），Ubuntu 源已切至清华 TUNA。
- 内核：`6.17.0-1032-nvidia`（默认启动，`linux-tools-6.17.0-1032-nvidia` 已装）；保留 `7.0.0-1019-nvidia` 作为 GRUB 回退项。
  - **禁止**随意 `apt-mark unhold` 或安装 `linux-nvidia-hwe-24.04` 新版：`7.0.0-1019` 存在双机 NCCL/RoCE `ibv_reg_mr_iova2` ENOMEM 回归。
- 驱动：`nvidia-driver-580-open 580.178.04-0ubuntu0.24.04.1`。
- 容器：Docker `29.6.2`、Compose `v5.2.0`、containerd `2.2.5`、NVIDIA Container Toolkit `1.20.0-1`。
  - `/etc/docker/daemon.json`：`json-file` 日志轮转 `50m × 10`，注册 `runtimes.nvidia` (`nvidia-container-runtime`)，默认 runtime 为 `runc`（GPU 容器用 `--gpus all` 或 `--runtime=nvidia`）。
  - `fulander` 已在 `docker` 组（新登录 shell 生效，免 `sudo docker`）。
- RDMA：`rdma-core` / `libibverbs1` / `ibverbs-providers` 等 11 个包均为 `50.0-2ubuntu0.2`。
- 资源策略：登录用户 `ulimit -l` = `unlimited`；CPU governor = `performance`；THP = `madvise`；两台各保留 16 GiB `/swap.img`（当前 0B 使用，跑基准时需核对 `pswpin/pswpout` 不增长）。
- 常用工具（2026-12-15 补齐）：`nvtop 3.4.0`（snap，已连 `hardware-observe`/`system-observe`）、`aria2c 1.37.0`、`git-lfs 3.4.1`、`uv/uvx 0.10.8`（`~fulander/.local/bin/`）、`htop`、`tmux`、`rsync`、`jq`、`perftest`（`ib_write_bw`）、`build-essential`、`cmake`、`python3-venv`。
- Docker GPU 用法：推荐 `docker run --rm --gpus all <image> ...`；若使用 `--runtime=nvidia`，必须同时传 `-e NVIDIA_VISIBLE_DEVICES=all -e NVIDIA_DRIVER_CAPABILITIES=compute,utility`（与 `gb10` 行为一致）。
- 内存基线：四台 GB10（含 `gb10`/`gb10-2`）物理内存、`MemTotal`（约 121.63 GiB）、`nvtop` GPU 可见内存（`121.627 GiB`）完全一致；空闲时 `MemAvailable` 约 118 GiB（`gb10`/`gb10-2` 当前可用仅 4–6 GiB 是因为正在跑生产 TP2 推理）。
- SSH 认证（2026-12-16 加固）：两台均已关闭密码与键盘交互登录，仅允许公钥认证。配置在 `/etc/ssh/sshd_config.d/10-key-only-auth.conf`（`PasswordAuthentication no`、`KbdInteractiveAuthentication no`、`PubkeyAuthentication yes`、`PermitEmptyPasswords no`），保留 `UsePAM yes`（`pam_limits` 的 `memlock=unlimited` 与 systemd 会话依赖它）。已验证 Mac（`M4Pro` / `MBA-M1`）、`x570`、CX-7 双机互访公钥登录正常，纯密码登录返回 `Permission denied (publickey)`。配置/回滚脚本：`execution/fulander-disable-ssh-password.sh`（回滚即删除该 drop-in 后 `sudo systemctl reload ssh`）。注意：本项只关闭 SSH 密码认证，未锁定 `fulander` 本地账号密码（本地控制台 / sudo 不受影响）。

## 3. 日常检查与维护命令

在 Mac 上执行：

```bash
# 双机健康验收（内核、驱动、linux-tools、RDMA、Docker runtime、memlock、failed_units）
ssh fulander-gb10-worker 'sudo -n /usr/local/sbin/fulander-gb10-maintenance verify'
ssh fulander-gb10-header 'sudo -n /usr/local/sbin/fulander-gb10-maintenance verify'

# 详细状态（含固件版本、包候选版本、apt hold、GRUB 默认项）
ssh fulander-gb10-worker 'sudo -n /usr/local/sbin/fulander-gb10-maintenance check'
ssh fulander-gb10-header 'sudo -n /usr/local/sbin/fulander-gb10-maintenance check'

# 变更前手动快照（写入 /var/backups/fulander-gb10-maintenance/<UTC>/）
ssh fulander-gb10-header 'sudo -n /usr/local/sbin/fulander-gb10-maintenance snapshot'
```

维护 wrapper 源码在 `execution/fulander-maintenance.sh`，安装器在 `execution/install-fulander-maintenance-sudoers.sh`。修改 wrapper 后需在两台重新执行安装器（或在已授权维护窗口内用 `install -o root -g root -m 0755` 更新）。

## 4. 大文件下载与 CX-7 同步（header → worker）

规则：模型权重、Docker 镜像归档、批量 deb 等大文件**只在 header 下载/构建一次**，再走 CX-7 同步到 worker。

```bash
# 1) 在 header 下载（外网大文件走代理；apt 已走 TUNA 无需代理）
ssh fulander-gb10-header
export https_proxy=http://192.168.88.2:7890 http_proxy=http://192.168.88.2:7890
# 若 88.2 上游拥塞，可换备用代理 http://192.168.88.75:10808 (SOCKS5: 10809)

# 2) 在 header 上经 CX-7 推送到 worker（~/.ssh/config 已将对方 hostname 指向 192.168.192.x）
rsync -a --info=progress2 /path/to/artifact/ fulander-gb10-worker:/home/fulander/artifact/

# 3) 校验一致性
sha256sum /path/to/artifact/file
ssh fulander-gb10-worker 'sha256sum /home/fulander/artifact/file'
```

- 实测单流 `rsync` over SSH：249.3 MiB / 1.01s ≈ **247.8 MiB/s（2.08 Gbps）**。
- 反向（worker → header）同样可直接 `rsync ... fulander-gb10-header:...`。
- 对端 `authorized_keys` 中的 CX-7 公钥带 `from="192.168.192.x"` 限制，仅允许从 CX-7 地址登录；Mac 管理网登录不受影响。
- **`x570` (NAS) 访问（2026-12-15 添加）**：`x570` 的登录公钥 `chriswang@chriswang-X570-AORUS-ELITE`（`~/.ssh/id_ed25519.pub`，与 `gb10`/`gb10-2` 授权的是同一把）已追加到两台 `~fulander/.ssh/authorized_keys`（无 `from=` 限制，走管理网 `192.168.88.0/24`，位于 CX-7 托管块之外）。`x570:~/.ssh/config` 已配置 `Host fulander-gb10-header`（`192.168.88.200`）与 `Host fulander-gb10-worker`（`192.168.88.177`），可直接 `ssh fulander-gb10-header` / `ssh fulander-gb10-worker`（原配置备份于 `x570:~/.ssh/config.bak-20261215-fulander`）。注意 `x570` 访问 CX-7 地址需先经 header/worker 跳转，管理网别名直达。

## 5. LLM Portal 接入（vps-tencent-tokyo，2026-12-16）

fulander 双机参照 `gb10` 1017 接入 `vps-tencent-tokyo`（`43.167.173.46`）的 private-llm 网关，**不改动 `gb10`/`gb10-2`**。证据与回滚细节见 `planning/02-working/2026-12-16-fulander-portal-onboarding.md`，脚本在 `execution/fulander-portal/`。

| 项 | 值 |
| --- | --- |
| Portal 站点名 | `fulander-head`（`onboardd` 状态 `active`） |
| header WireGuard | `wg0` = `10.77.0.17/24`，MTU 1280，`wg-quick@wg0.service`（enabled），Endpoint `43.167.173.46:51820` |
| 对外模型名 | `FA-DeepSeek-V4.1-Flash-1214` → `openai/DeepSeek-V4.1-Flash-1214` @ `http://10.77.0.17:8890/v1` |
| 推理配方 / 镜像 | `~/project/dsv41-1214-tf` @ `67f7fe4`（`derisked` 变体），镜像 `tensorfold-dsv41:dsv41-mul1-tp2-9138fe74f19f`（补丁 0001–0076） |
| 关键引擎参数 | `CONTEXT=524288`、`POOL_TOKENS=1572864`（1.5M，2.62 GiB/rank）、`PARALLEL=4`、`SESSION_SLOTS=1`、`SESSION_RAM_MIB=64`、`KV_SPLIT=0` |
| 路由 tags / 参数 | `["dell", "home"]`；`allowed_openai_params=["reasoning_effort"]`；`connect_timeout=5`、`timeout=600` |
| compat 输出守护 | VPS `~/docker/LLM-Portal/.env`：`FA-DeepSeek-V4.1-Flash-1214` 上限 `max_tokens=65536`、默认 `thinking_budget=16384` |
| 指标链路 | header `:8890/metrics` → 用户服务 `llm-metrics-adapter`（`:8891`，已开 `loginctl enable-linger fulander`）→ `~/private-llm-node-agent` 的 `vmagent` + `dcgm-exporter`（`127.0.0.1:9400`，`GOMEMLIMIT=128MiB`）→ VPS `10.77.0.1:8428`（标签 `site=fulander`、`instance=fulander-head`） |
| 视觉 sidecar | `VISION_ON_WORKER=1`：运行在 worker，经 CX-7 `192.168.192.177:18950` 私有二进制协议通信（非 HTTP，勿用 curl 探测） |
| 内存保护 | `POOL_TOKENS=1572864`（2.62 GiB/rank）+ header `SESSION_RAM_MIB=64`（4 槽位共 256 MiB 常驻，溢出落 NVMe `/sessions`）+ `dcgm-exporter` ~0.5 GiB；双机 memguard 软底线 **2.5 GiB** / 硬底线 1 GiB（对齐 `gb10`）；67f7fe4 实测 header `MemAvailable` ~6.4 GiB、worker ~5.6 GiB |
| Docker 构建代理 | header `~/.docker/config.json` 已配 `proxies.default`（`http://192.168.88.2:7890`，0600，`noProxy` 含内网段），避免 `prepare.sh` 构建时 GitHub Releases 下载卡死 |

日常检查：

```bash
# header 隧道与指标
ssh fulander-gb10-header 'sudo wg show wg0; systemctl is-active wg-quick@wg0; systemctl --user is-active llm-metrics-adapter; cd ~/private-llm-node-agent && docker compose ps'

# VPS 侧站点与模型（在 VPS 上执行，密钥只从 .env 读入内存）
ssh vps-tencent-tokyo 'curl -sS -m 5 http://10.77.0.17:8890/v1/models | head -c 120; echo'

# 端到端验收（隧道、LiteLLM、compat OpenAI/Anthropic 守护、公网 HTTPS、4 路并发）
scp execution/fulander-portal/verify-portal-e2e.sh vps-tencent-tokyo:/tmp/verify.sh
ssh vps-tencent-tokyo 'bash /tmp/verify.sh; rc=$?; rm -f /tmp/verify.sh; exit $rc'
```

注意：
- LiteLLM 1.96.2 在 2 vCPU VPS 上冷启动约 **55 秒**，`:4000` 刚重建时短暂 `000/502` 属启动过程，等 `/health/liveliness` 返回 200。
- 重建 `litellm` 或 `private-llm-compat` 后容器 IP 可能变化，外部 `nginx-sub2api` 会缓存旧上游 IP；若公网 443 返回 502，执行 `ssh vps-tencent-tokyo 'docker exec nginx-sub2api nginx -s reload'`。
- 站点重新接入用 `execution/fulander-portal/onboard-site.sh`（幂等，token 走 stdin）。
- **1214 多轮前缀缓存与内存加固（2026-12-16 修复）**：早期 `f0e2a37` 配方在 `PARALLEL=4` 且未设 `TF_DSV41_SESSION_SLOTS=1` 时会关闭多轮前缀续算（每轮 `cached_tokens=0`、30K prompt TTFT ~13s）；而只开 `SESSION_SLOTS=1` 保留默认 `SESSION_RAM_MIB=256` + 2M pool 时，4 槽位长会话与多路冷 prefill 会压破 memguard 底线（portal 报 500 Connection error）。2026-12-16 11:09 起配方升级至 **`67f7fe4`**（上游已收编 `1c2f611` 原生透传 `SESSION_SLOTS`、`52e2cee` 默认 `POOL_TOKENS=1572864`，并新增补丁 `0075 SharedFeedbackLost` / `0076 vision prefix cache`），`scripts/local.sh` 固化 `SESSION_SLOTS=1`、`SESSION_RAM_MIB=64`、`VISION_ON_WORKER=1`、`POOL_TOKENS=1572864`、`MEMGUARD_GIB=2.5`（备份与验证脚本见 `execution/llm-profiles/20261216-fulander-ds41-1214/`）。正常启动日志应为 `sessions on (every slot)`，长会话缓存命中率 98–99.9%、TTFT 1.3–2.4s。**注意**：`gb10` 备好的 `20261215-tf-ds41-1214` profile 尚未开 `SESSION_SLOTS`，将来在 `gb10` 激活前需同步评估升级与内存预算。

## 6. 临时 sudo 收敛（软件装完后必做）

当前两台存在临时全量免密 sudo `/etc/sudoers.d/99-fulander-setup-nopasswd`（2026-12-15 应用户要求为后续安装 Docker/推理栈放开）。**集群软件安装完成后立即收敛**：

```bash
ssh -t fulander-gb10-worker 'sudo rm -f /etc/sudoers.d/99-fulander-setup-nopasswd && sudo visudo -c'
ssh -t fulander-gb10-header 'sudo rm -f /etc/sudoers.d/99-fulander-setup-nopasswd && sudo visudo -c'
```

收敛后 `sudo -n true` 应失败，仅 `sudo -n /usr/local/sbin/fulander-gb10-maintenance <子命令>` 免密可用。

## 7. 回滚与恢复

1. **内核回滚**：若 `6.17.0-1032-nvidia` 无法启动或驱动异常，在机器 GRUB 菜单（默认显示 5 秒）选择 `Advanced options for DGX OS GNU/Linux` → `DGX OS GNU/Linux, with Linux 7.0.0-1019-nvidia`。进入系统后如需固定回退，可调整 `/etc/default/grub.d/zz-fulander-kernel.cfg` 的 `GRUB_DEFAULT` 后执行 `sudo update-grub`。
2. **配置回滚**：`/var/backups/fulander-gb10-maintenance/<UTC>/` 保存了变更前的 `daemon.json`、`grub/`、`hostname`、`hosts`、`ubuntu.sources`、`nm-connections` 与 `dpkg-versions.tsv`。
   - Docker 配置回滚：恢复备份的 `daemon.json` → `sudo dockerd --validate --config-file /etc/docker/daemon.json` → `sudo systemctl restart docker`。
   - Fabric 回滚：`sudo nmcli connection down fulander-gb10-cx7 && sudo nmcli connection delete fulander-gb10-cx7`（不影响管理网 `enP7s7`）。
3. **Portal 接入回滚**：VPS 调 `POST http://127.0.0.1:8100/onboard/admin/revoke`（body `{"site":"fulander-head"}`，带 `x-admin-token`）即可摘除 WG peer 与 LiteLLM deployment；header 执行 `cd ~/private-llm-node-agent && docker compose down`、`systemctl --user disable --now llm-metrics-adapter`、`sudo systemctl disable --now wg-quick@wg0`。VPS 配置备份为 `.env.bak-20261216-fulander`、`/etc/wireguard/wg0.conf.bak-20261216-fulander`、`onboardd.db.bak-20261216-fulander`。
4. **固件**：当前已是最新 xFusion LVFS 版本，未刷写新 capsule；旧 capsule 存档在 `gb10:~/fw-xfusion-20260921/`。

## 8. 部署检查单

- [x] 双机 RoCE/NCCL 运行验证（DS 1214 TP2 经 `rocep1s0f1` / `rocep1s0f0` GID 3 正常推理，无 `ibv_reg_mr_iova2` ENOMEM）。
- [x] 接入 `vps-tencent-tokyo` LLM-Portal（`FA-DeepSeek-V4.1-Flash-1214`）并通过 8/8 端到端验收。
- [ ] 确认维护窗口与业务端口规划（避免与 `gb10` 集群 `192.168.88.181:8890` 等入口混淆）。
- [ ] 按工作区 Recipe Adoption / Recipe Version Rollout 策略，在 header 准备本地化 profile 与独立镜像 tag，经 CX-7 同步 worker。
- [ ] 部署完成并稳定后，执行第 6 节收敛临时 sudo。
