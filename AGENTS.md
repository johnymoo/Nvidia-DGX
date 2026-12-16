# GB10 DeepSeek Deployment Workspace

## Mission

Deploy and verify `DeepSeek-V4-Flash-0731` across two NVIDIA GB10 / DGX Spark
hosts. Preserve enough evidence that another engineer can reproduce, operate,
and troubleshoot the deployment.

## Hosts

Use the exact lowercase SSH aliases from `~/.ssh/config`:

- `gb10`: head candidate, `chriswang@192.168.88.181`
- `gb10-2`: worker candidate, `admin@192.168.88.198`
- `fulander-gb10-header`: second cluster head, `fulander@192.168.88.200` (hostname `fulander-gb10-header`, formerly `spark-4d6d`)
- `fulander-gb10-worker`: second cluster worker, `fulander@192.168.88.177` (hostname `fulander-gb10-worker`, formerly `spark-0d8e`)

Do not store credentials, private keys, tokens, or sudo passwords in this
workspace. Treat existing services on either host as user workloads. Inventory
and preserve them unless the user explicitly authorizes replacement.

Temporary sudo state (2026-12-15): on the two `fulander` hosts only, the user
authorized `/etc/sudoers.d/99-fulander-setup-nopasswd` (`NOPASSWD: ALL`) during
software installation. Remove it once installation completes (see
`planning/03-core/12-fulander-gb10-runbook.md`); keep `gb10` / `gb10-2`
unchanged. `fulander` runs kernel `6.17.0-1032-nvidia` + driver `580.178.04`
(held; do not upgrade to kernel 7.0, which has a multi-node RoCE ENOMEM
regression).

SSH hardening (2026-12-16): both `fulander` hosts are key-only for SSH via
`/etc/ssh/sshd_config.d/10-key-only-auth.conf` (`PasswordAuthentication no`,
`KbdInteractiveAuthentication no`, `PubkeyAuthentication yes`; `UsePAM yes`
kept for `pam_limits`/systemd sessions). Installer:
`execution/fulander-disable-ssh-password.sh`. The `fulander` local account
password is not locked.

LLM Portal (`vps-tencent-tokyo`, 2026-12-16): `fulander-gb10-header` is
registered as site `fulander-head` on WireGuard `wg0` = `10.77.0.17/24` (MTU
1280, `wg-quick@wg0`), serving `FA-DeepSeek-V4.1-Flash-1214` →
`http://10.77.0.17:8890/v1` (tags `dell,home`; compat caps `max_tokens=65536`,
`thinking_budget=16384`). Metrics flow `:8890` → user service
`llm-metrics-adapter` (`:8891`, linger enabled) → `~/private-llm-node-agent`
(`vmagent` + `dcgm-exporter`, `site=fulander`, `instance=fulander-head`).
The 1214 recipe (`~/project/dsv41-1214-tf` @ `67f7fe4`, image
`tensorfold-dsv41:dsv41-mul1-tp2-9138fe74f19f`, patches 0001–0076) runs with
`SESSION_SLOTS=1`, `SESSION_RAM_MIB=64`, `VISION_ON_WORKER=1` (CX-7
`192.168.192.177:18950`), `POOL_TOKENS=1572864` (1.5M), and `MEMGUARD_GIB=2.5`
(`scripts/local.sh`) — without `SESSION_SLOTS=1` at `PARALLEL=4`, or with
default `SESSION_RAM_MIB=256` + 2M pool, 200K+ / multi-stream sessions trip
the memguard. `dcgm-exporter` stays enabled as on `gb10`. Profile/patch/rollback: `execution/llm-profiles/20261216-fulander-ds41-1214/`.
Scripts: `execution/fulander-portal/`; runbook:
`planning/03-core/12-fulander-gb10-runbook.md` §5. After recreating `litellm`
or `private-llm-compat` on the VPS, reload `nginx-sub2api` (`nginx -s reload`)
so it picks up new container IPs.

## Head-Worker Data Transfers (policy 2026-10-01)

Bulk data between `gb10` and `gb10-2` (weights, datasets, checkpoints,
backups between the pair) goes over the ConnectX-7 fabric interface, not the
LAN:

- `gb10` `enp1s0f0np0` = `192.168.192.181`; `gb10-2` `enp1s0f0np0` =
  `192.168.192.198` (RDMA device `rocep1s0f0`, state ACTIVE, RTT ~0.1 ms,
  ~280 MB/s measured with plain rsync over ssh 2026-10-01).
- Host-to-host `rsync`/`scp`/`tar` between the two GB10 nodes therefore
  target `admin@192.168.88.198`-equivalent fabric addresses:
  `admin@192.168.192.198` (head→worker) and
  `chriswang@192.168.192.181` (worker→head). Batch-mode ssh works on the
  fabric addresses with the same keys.
- Transfers to `x570` (NAS) stay on the LAN: `chriswang@192.168.88.75`.
- `fulander` pair (added 2026-12-15): download/build large artifacts once on
  `fulander-gb10-header`, then transfer to `fulander-gb10-worker` over their
  dedicated CX-7 cable. Header uses `enp1s0f1np1` = `192.168.192.200` (RDMA
  `rocep1s0f1`); worker uses `enp1s0f0np0` = `192.168.192.177` (RDMA
  `rocep1s0f0`); MTU 9000, IPv6 disabled on fabric so IPv4 RoCE v2 is `GID[3]`.
  Each node's `~fulander/.ssh/config` maps the peer's hostname to its CX-7 IP
  (keys restricted with `from=<peer CX-7 IP>`); measured 247.8 MiB/s with
  single-stream rsync over ssh on 2026-12-15. `x570` (`chriswang@192.168.88.75`,
  `~/.ssh/id_ed25519`) is authorized on both `fulander` hosts over the LAN and
  has `Host fulander-gb10-header` / `Host fulander-gb10-worker` aliases in its
  `~/.ssh/config` (added 2026-12-15).

## Model Download Proxy (policy 2026-09-19)

All model weight / large artifact downloads on `gb10` and `gb10-2` go through
the LAN proxy at `192.168.88.2`:

- HTTP proxy: `http://192.168.88.2:7890` (primary; works for
  `http_proxy`/`https_proxy`, curl, hf CLI, git).
- SOCKS5: `socks5://192.168.88.2:7891` (equivalent route; needs SOCKS
  support in the client, e.g. curl `--socks5-hostname` or
  `requests[socks]`).
- Alternate route (added 2026-09-25): the x570 host runs mihomo bound to its
  LAN IP — HTTP `http://192.168.88.75:10808`, SOCKS5
  `socks5://192.168.88.75:10809`. Both verified reachable from `gb10`
  (2026-09-25); use it when `192.168.88.2` is down or saturated.
- Single-connection throughput fluctuates roughly 0.2–2.6 MB/s with the
  upstream node, so download big weights with a multi-connection tool
  (aria2c, `hf_transfer`, or parallel ranged curls) and re-run on stall
  before suspecting the proxy.
- Never commit proxy credentials or private keys to this workspace.

Superseded (2026-09-19, hardened 2026-09-25): the gb10-local stack —
`sing-box.service`, `xray.service` (10808/10809), `dns-proxy.service`, and the
`update-vpn-ip.timer`/`proxy-sub-update.sh` subscription updater that kept
silently reviving them on every upstream IP rotation — is stopped, and all
five unit files are parked in `/etc/systemd/system/disabled-20260925-proxy-stack/`
on `gb10` with masked placeholders in place. To restore: move the files back,
`systemctl daemon-reload`, `systemctl unmask`. The 2026-09-19 trim notes are
in `planning/02-working/2026-09-19-gb10-service-trim.md`; the 09-25 forensics
are in `planning/02-working/2026-09-25-glm53-nvfp4-concurrency-validation-plan.md`.
The older `192.168.88.109:1087` Mac V2rayU route remains deprecated (throttled).

## Eval Agent (policy 2026-09-21)

评测默认 agent 用 pi agent,不要用 codex 跑评测。

更新 (2026-10-01,取代上方 2026-09-03 守护记录):gb10 的 codex app-server 守护
已清理;确认 systemd(系统+用户单元含单元文件内容)、crontab、XDG autostart、
rc 文件均无 codex 自启项——**gb10 重启后 codex 不会自行回来**。清理期间进程反复
复活的真实来源是 Mac 上正在运行的 ChatGPT.app(Codex 桌面端):它把 gb10 注册为
远程主机,自动重连 `ssh gb10 … codex app-server proxy`,由 proxy 拉起 app-server
守护(PPID 1 孤儿)。已在 gb10 安装守卫:`~/.npm-global/bin/codex` 由符号链接换为
shim,仅拒绝 `app-server` 子命令并退出,其余 codex CLI 不受影响。恢复:
`ln -sf ../lib/node_modules/@openai/codex/bin/codex.js ~/.npm-global/bin/codex`
(注意 `npm -g` 升级 codex 会重建链接、静默移除守卫)。彻底关掉需在 ChatGPT.app
设置中移除 gb10 远程主机或退出该 app。

## Model Profiles (policy 2026-09-25)

gb10 上所有推理模型(GLM-5.3 NVFP4/B12X 现网、MiaAI EXL3、DS Vision-Exp)统一放
在 `gb10:~/project/LLM/profiles/`,**启动/切换/回滚只走各 profile 的
`active-profile.sh`**(互斥停止所有栈 + 校验端口清空 + 写 `ACTIVE` 记录)。
禁止直接 compose up 或 `docker start` 旧容器绕过互斥。重启后不自启,按
`~/project/LLM/ACTIVE` 手动重新激活;规则详见 `gb10:~/project/LLM/AGENTS.md`
(正本 `execution/llm-profiles/ds-vision-exp/AGENTS.md`)。实验/证据链见
`planning/02-working/2026-09-25-gb10-llm-profile-mechanism.md` 与
`planning/03-core/11-gb10-config-ab-ledger.md`。

## Recipe Adoption (policy 2026-10-01)

下载/克隆任何推理配方(上游 start.sh、prepare 脚本等)之后,**先更新为本地版本再执行**:

1. 先写本地配置文件(如 `scripts/local.sh`、`.env` 覆盖):worker 地址、权重/drafter
   revision 锁定到本地已有快照、端口(对外一律 8890)、代理依赖;
2. 检查脚本对 worker 的假设(worker 无代理、无免密 sudo):涉及 worker 直连外网
   下载的,一律改为 head 下载一份 + 内网(CX7 192.168.192.x 或 LAN 88.x)同步到
   worker;
3. 再注册为本工作区 profile(`execution/llm-profiles/` + gb10
   `~/project/LLM/profiles/<name>/active-profile.sh`,互斥停启 + 8890 校验 +
   ACTIVE 记录),之后只走 profile 激活。

先例:`execution/llm-profiles/tf-miaai-neko/`(MiaAI TensorFold 配方本地化)。

## Chinese Writing (policy 2026-11-12)

中文文档与汇报不要生硬直译英文工程黑话,用中文工程文档的既有说法:

- "leg"(A/B 测试中的一组)→ 写「组」「变体」「分支」,**不写「腿」**(如
  stock 组 / ablit 组,不写 stock 腿 / ablit 腿);
- "battery"(一组测试)→ 写「测试套件」「验收测试」或直接说「测试」,**不写
  「电池」**(如"验证测试套件",不写"验证电池");
- 其余同理:对照(不是"对表")、冒烟测试、回归、灰度、网关、指引,优先既有
  说法;拿不准的词换成一句平实的中文描述。

## Recipe Version Rollout (policy 2026-10-03)

新配方/新引擎版本采用"**先备后切**",避免模型切换出现空档:

1. **并行目录**:每个配方版本独立 checkout(`~/project/<recipe>-vXX`),互不相碰;
   本地化(`scripts/local.sh`、`prepare.sh` 改动、本地补丁)按版本各自移植。
2. **独立镜像 tag**:本地构建一律换 tag(如 `tensorfold-glm53:v0.6.0-miav14`),
   禁止覆盖现网 tag;镜像与 worker 同步完成后才允许切换。
3. **切换只走 profile** `active-profile.sh`(互斥停启 + 8890 校验 + ACTIVE 记录),
   切换窗口 = 重启时长本身;新 profile 首次激活先跑验证测试套件,再接 portal 流量。
4. **旧版保一键回退**:被替换版本的 profile、镜像、权重、prepared 全部原样保留,
   旧 profile 一键启动不得触发下载/构建(start.sh readiness 检查必须本地全绿);
   回滚 = 激活旧 profile。
5. **互斥注册对偶更新**:新 profile 的停止列表包含所有已知栈目录;旧 profile 的
   停止列表同步加上新目录(两边都要,防止绕过互斥)。
6. **本地补丁走构建期**:对 site-packages 的修改写成 `patches/NNNN-*.patch` 在
   镜像构建时应用,**不用运行时整文件 overlay**——上游补丁若也改同一文件,
   运行时挂载会静默回退它们(0069 usage-chunk 取代 http.py overlay 的教训:
   v1.4 有 5 个补丁同改该文件)。补丁编号避开上游已占用段(上游 0069/0070
   被占后本地改号 0090)。追踪上游收编点,引擎版本到位后删除本地补丁
   (如 TF ≥0.6.3 后删 0090)。
7. **换权重同流程先行**:新 checkpoint head 下载(代理多连接)+ CX7 同步
   worker + `tensorfold info` 校验可读,全部在切换前完成。EXL3-MCG checkpoint
   出厂即物化,**引擎侧无 per-checkpoint 预构建产物**(2026-10-03 勘误,旧
   "prepared 重建 ~1h"说法指权重重新下载/同步场景),切换成本 = 一次重启
   窗口(权重加载 ~5min);激活后先跑热身探针(fresh-boot autotune 首轮偏慢)
   再接流量;量化批次不同的权重需重跑精度门禁,不可沿用旧权重结论。

先例:`20261003-tf-miaai-v14` 全备后当日顶班、同日被 `20261003-tf-miaai-v15`
(PARALLEL=8)无缝接替——回滚链 v15 → v14 → tf060 三级一键可回。

## Remote Waiting (policy 2026-10-01)

等待远端事件(端口就绪、进程退出、下载完成)**不要在前台交互命令里 `sleep` 轮询**
——既阻塞会话又容易被取消。做法:

1. 把等待循环放到目标主机上(nohup watcher,条件满足时写状态文件/日志);
2. 通知走定时巡检(cron)或后台任务回调,巡检"只观察、按分支处理",不在巡检里
   杀进程;
3. 主会话只在顺路操作该主机时捎带看一眼状态文件。

## Information Flow

- `planning/01-raw`: upstream repositories, raw captures, papers, and unvetted
  research. Contents are Git-ignored except for its README.
- `planning/02-working`: checked observations, experiments, alternatives, and
  preliminary conclusions usable by implementation work.
- `planning/03-core`: current, directly executable runbooks, configuration
  contracts, recovery steps, and verified acceptance evidence.
- `execution`: project-owned scripts and small configuration templates used to
  perform or verify the deployment. Never commit secrets.

Promote information only after checking it against the live hosts or a cited
upstream source. When live state changes, update the evidence date and mark old
conclusions as superseded instead of silently rewriting history.

## Deployment Acceptance

A deployment is complete only when:

1. both hosts participate in the same distributed inference process;
2. the head exposes an OpenAI-compatible API;
3. model identity and runtime configuration match the intended 0731 checkpoint;
4. deterministic generation, concurrent requests, and a bounded soak test pass;
5. logs show both ranks and no fatal NCCL, CUDA, OOM, or worker-loss errors;
6. start, status, stop, rollback, and recovery commands are recorded in
   `planning/03-core`.
