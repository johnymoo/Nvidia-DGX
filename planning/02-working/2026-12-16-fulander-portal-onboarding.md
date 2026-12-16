# 2026-12-16 fulander 集群接入 vps-tencent-tokyo LLM-Portal（FA-DeepSeek-V4.1-Flash-1214）

状态：**已完成并验收通过（8/8 PASS）**。`gb10` / `gb10-2` 生产服务全程只读，未做任何变更。

## 1. 目标与参照

- 用户要求：fulander 集群已完成 DS 1214 部署，参照 `gb10` 1017 的配置，把新节点部署到
  `vps-tencent-tokyo` 的 LLM-Portal，模型端点名前面加 `FA`。
- 用户确认：
  - 端点名：**`FA-DeepSeek-V4.1-Flash-1214`**（上游模型 ID 仍为 `DeepSeek-V4.1-Flash-1214`）。
  - 范围：**全套对齐**（WireGuard 站点接入 + LiteLLM 注册 + compat 输出守护 + vmagent/DCGM 指标上报）。

## 2. 变更前基线（2026-12-16 07:29–07:35 +08）

- `fulander-gb10-header`（`192.168.88.200`）：
  - `dsv41-1214-exl3-tf` + `dsv41-vision`（`127.0.0.1:18950`）已运行 3 小时，镜像
    `tensorfold-dsv41:dsv41-mul1-tp2-c2340e605303`。
  - `:8890/v1/models` 返回 `DeepSeek-V4.1-Flash-1214`（CONTEXT 524288 / POOL 2097152 /
    PARALLEL 4 / reasoning high）；`/v1/chat/completions` 与 `/chat/completions` 均存在（空 body 400）。
  - `MemAvailable` ~4.1 GiB；`memguard.sh run dsv41-1214-exl3-tf 2.0 … 4 1`（软底线 2.0 GiB/4s，硬底线 1 GiB）。
  - 未安装 `wireguard-tools`；无 `wg0`；用户 `fulander` `Linger=no`。
- `fulander-gb10-worker`（`192.168.88.177`）：rank 1 `Up 3 hours`，`rocep1s0f0 GID 3 (192.168.192.177)`，
  NCCL `NET/IB (128 connections)`，`rank 1: loaded, following rank 0`。
- `vps-tencent-tokyo`（`43.167.173.46`）：
  - LiteLLM 1.96.2（`:4000`）、compat（`:8400`）、console（`:8300`）、onboardd（`:8100`）、
    VictoriaMetrics（`10.77.0.1:8428`）、`private-llm-wireguard`（宿主机 `wg0`，`10.77.0.1/24`，UDP 51820）。
  - `gb10` 1017 路由：`DeepSeek-V4.1-Flash-1017` → `openai/DeepSeek-V4.1-Flash-1017` @
    `http://10.77.0.11:8890`，tags `["dell","home"]`，`allowed_openai_params=["reasoning_effort"]`，
    `connect_timeout=5`，`timeout=600`。
  - `.env` 原有输出守护：`COMPAT_MAX_TOKENS_CAPS=DeepSeek-V4.1-Flash-1017:65536`、
    `COMPAT_THINKING_BUDGETS=DeepSeek-V4.1-Flash-1017:16384`。

### 备份

- VPS：
  - `~/docker/LLM-Portal/.env.bak-20261216-fulander`
  - `/etc/wireguard/wg0.conf.bak-20261216-fulander`
  - `/var/lib/private-llm/onboardd/onboardd.db.bak-20261216-fulander`（SQLite 在线 backup API）
- fulander header：`sudo /usr/local/sbin/fulander-gb10-maintenance snapshot` →
  `/var/backups/fulander-gb10-maintenance/20261215T233507Z`

## 3. 实施内容

### 3.1 WireGuard 站点接入（`fulander-head`）

- 使用 portal 原生 `onboardd` 流程（脚本 `execution/fulander-portal/onboard-site.sh`）：
  - header 安装 `wireguard-tools 1.0.20210914`，私钥仅保存在本机 `/etc/wireguard/wg0.key`（0600）。
  - 站点公钥：`oSGTD7fM3Wr5gVE3jB7P2+ZMxJUKxYRFgqWaPAhXk0o=`
  - `onboardd` 分配 WG 地址：**`10.77.0.17/24`**（`10.77.0.12` 等低位地址已被历史 token/站点占用）。
  - `/etc/wireguard/wg0.conf`：MTU 1280，Peer `m55/so/r7ykOrn2arnsAfERqguEQmwJqCdeRdRB6UTQ=`，
    `Endpoint = 43.167.173.46:51820`，`AllowedIPs = 10.77.0.0/24`，`PersistentKeepalive = 25`；
    `wg-quick@wg0.service` 已 enable + active。
  - `/etc/sysctl.d/99-private-llm-tunnel.conf`：`bbr` + `fq` + `rmem_max/wmem_max = 7500000`。
  - VPS `/etc/wireguard/wg0.conf` 已持久化 `# peer fulander-head` 块，`onboardd.db` 状态 `active`。
  - `/onboard/confirm` 返回 `{"registered": true, "status": "active", "models": ["FA-DeepSeek-V4.1-Flash-1214"], "errors": []}`。

### 3.2 LiteLLM 模型注册

经 `onboardd` 调用 LiteLLM `/model/new` 创建（DB 密文落库，经 `/model/info` 解密核对）：

| 字段 | 值 |
|---|---|
| `model_name` | `FA-DeepSeek-V4.1-Flash-1214` |
| `model` | `openai/DeepSeek-V4.1-Flash-1214` |
| `api_base` | `http://10.77.0.17:8890/v1` |
| `api_key` | `none` |
| `tags` | `["dell", "home"]`（与 gb10 1017 相同，`dell`/`home` 分组 Key 均可路由） |
| `allowed_openai_params` | `["reasoning_effort"]` |
| `connect_timeout` / `timeout` | `5` / `600` |

注册后 LiteLLM 模型总数 7 → 8，原有 7 条路由不变。

### 3.3 compat 输出守护（VPS `~/docker/LLM-Portal/.env`）

```dotenv
COMPAT_MAX_TOKENS_CAPS=DeepSeek-V4.1-Flash-1017:65536,FA-DeepSeek-V4.1-Flash-1214:65536
COMPAT_THINKING_BUDGETS=DeepSeek-V4.1-Flash-1017:16384,FA-DeepSeek-V4.1-Flash-1214:16384
```

- 执行 `docker compose up -d compat` 时，compose 按依赖同时重建了 `private-llm-postgres` 与 `litellm`
  （冷启动约 55s 恢复 `:4000` 200）；容器重建后 IP 变化导致 `nginx-sub2api` 缓存旧上游 IP 出现短暂 502，
  执行 `docker exec nginx-sub2api nginx -s reload` 后公网 `/health/liveliness` 恢复 200、compat 无鉴权 401。
  **运维教训：在 VPS 上重建 `litellm`/`compat` 后，顺手 `nginx -s reload` 外部 nginx 并探测公网 443。**

### 3.4 指标上报（`fulander-gb10-header`）

- `sudo loginctl enable-linger fulander`（原 `Linger=no`，否则 SSH 退出后用户服务会停）。
- `~/llm-metrics-adapter/adapter.py`（与 `gb10` 同源）+ 用户服务 `llm-metrics-adapter.service`：
  `:8890/metrics` → `:8891/metrics`（12 MiB RSS）。
- `~/private-llm-node-agent/`（`execution/fulander-portal/node-agent/`）：
  - Docker Hub 直连被 reset，改为从 `gb10` 只读 `docker save` 经 LAN 流式 `docker load` 到 header；
    两镜像 RootFS layer diff ID 与 `gb10` 完全一致：
    - `victoriametrics/vmagent:v1.127.0`：`b4e28dd1e067afcb…`
    - `nvcr.io/nvidia/k8s/dcgm-exporter:4.4.1-4.6.0-ubuntu22.04`：`985c4f45ad68165c…`
  - `.env`：`SITE_NAME=fulander`、`NODE_INSTANCE=fulander-head`、`LLM_METRICS_PORT=8891`、
    `VM_REMOTE_WRITE_URL=http://10.77.0.1:8428/api/v1/write`、`DCGM_GOMEMLIMIT=128MiB`。
  - 运行占用：`vmagent` 11.1 MiB、`dcgm-exporter` 397 MiB（`GOMEMLIMIT=128MiB` 下较 gb10 的 512 MiB 更低）；
    启动后 header `MemAvailable` 3.7 GiB，远高于 memguard 2.0 GiB 底线。

## 4. 验收结果（2026-12-16 07:40 +08）

`execution/fulander-portal/verify-portal-e2e.sh`：**pass=8 fail=0**

1. VPS → `10.77.0.17` ping 通；`http://10.77.0.17:8890/v1/models` 返回 `DeepSeek-V4.1-Flash-1214`。
2. LiteLLM 直连 `:4000`：确定性请求返回 `FULANDER_PORTAL_OK`，`finish=stop`，
   `completion_tokens=15`（reasoning 7），上游自报 decode 116.4 tok/s。
3. compat OpenAI `:8400/v1/chat/completions`（`max_tokens=131072`）：
   - 响应头 `x-portal-thinking-budget: 16384`；日志 `compat.max_tokens_clamped {131072 → 65536}`。
   - 正确回答 `42`，`finish=stop`。
4. compat Anthropic `:8400/v1/messages`（`max_tokens=70000`）：
   - 日志 `compat.max_tokens_clamped {70000 → 65536}` + `compat.thinking_budget_applied {16384}`。
   - 正确回答 `54`，`stop_reason=end_turn`。
5. 公网 `https://private-llm.onlyservice.io/v1/chat/completions`：HTTP 200，
   `chat_template_kwargs.enable_thinking=false` 生效（`reasoning_tokens=0`）。
6. 4 路并发（PARALLEL=4）经 compat：4/4 `finish=stop`，每路 ~49 completion tokens，总墙钟 1.82s。
7. VictoriaMetrics：`up{site="fulander",instance="fulander-head"}` 两个 job（llm/dcgm）均为 1；
   共 262 条序列，含 `vllm:num_requests_running`、`llamacpp:predicted_tokens_seconds`、`DCGM_FI_DEV_GPU_UTIL`。
8. 双机日志与内存：header rank 0 记录全部请求（含 `10.77.0.1` 来源），worker rank 1 正常跟随，
   双机 10 分钟窗口 0 条 fatal/NCCL/CUDA/OOM 错误，memguard 无击杀/低内存记录。

## 5. 回滚

- 摘除 portal 路由与站点（VPS 本机执行，读 `.env` 的 `ONBOARD_ADMIN_TOKEN`）：
  `POST http://127.0.0.1:8100/onboard/admin/revoke -d '{"site":"fulander-head"}'`
  （自动摘 WG peer、删 `wg0.conf` 块、删该 WG IP 的 LiteLLM deployment）。
- 还原 compat `.env`（去掉 `FA-…` 两项）后 `docker compose up -d compat`，并 `docker exec nginx-sub2api nginx -s reload`。
- header 停用指标与隧道：
  `cd ~/private-llm-node-agent && docker compose down`；
  `systemctl --user disable --now llm-metrics-adapter`；
  `sudo systemctl disable --now wg-quick@wg0`（确认不再需要时可删 `/etc/wireguard/wg0.conf` 与 `99-private-llm-tunnel.conf`）。
- VPS 备份还原：`.env.bak-20261216-fulander`、`/etc/wireguard/wg0.conf.bak-20261216-fulander`。

## 6. 后续待办

- fulander 双机临时全量免密 sudo（`/etc/sudoers.d/99-fulander-setup-nopasswd`）仍按用户要求保留，
  待集群软件全部装完后按 `planning/03-core/12-fulander-gb10-runbook.md` 第 6 节收敛。

## 7. 追加：多轮缓存全部「未命中」的根因与修复（2026-12-16 08:20–08:35 +08）

- **现象（用户 portal 截图）**：`dsh-310p-2`（`home` 组）经公网调用 `FA-DeepSeek-V4.1-Flash-1214`，
  6 轮会话读 Token 从 30,638 涨到 34,605，缓存 Token 每轮都是「未命中」，首字延迟 12.2s→13.8s。
- **定位**：`fulander-gb10-header` 启动日志有
  `warning(dsv41): sessions: off with 4 live slots (TF_DSV41_SESSION_SLOTS=1 opens them over every slot; ...)`，
  `slots: 4 live ... sessions off`。1214 引擎的多轮前缀续算依赖 sessions 存储；上游配方未透传
  `TF_DSV41_SESSION_SLOTS`，导致 `PARALLEL=4` 下不保留 prompt state（portal 仅如实展示 `cached_tokens=0`）。
- **修复（经用户批准重启窗口）**：备份原文件至 header `~/fulander-bootstrap/backup-20261216-session-slots/`，
  用 `execution/llm-profiles/20261216-fulander-ds41-1214/apply-session-slots.py` 在 `scripts/config.sh`
  透传 `SESSION_SLOTS`、`scripts/local.sh` 设 `SESSION_SLOTS=1`；`DRY_RUN=1 PREPARE=0 ./start.sh`
  确认双 rank 均带 `-e TF_DSV41_SESSION_SLOTS=1` 后执行 `PREPARE=0 bash ./start.sh restart`（327s 就绪，烟测通过）。
- **验收**：
  - 启动日志 `sessions on (every slot)`，`/v1/models` `prompt_cache=true`。
  - 16.4K tokens 三轮探针：Turn 1 冷启 `cached=0` / TTFT 5.76s → Turn 2 `cached=16,368` / TTFT **0.34s** →
    Turn 3 `cached=16,400` / TTFT **0.36s**（命中率 99.8%）。
  - 4 路并发 4/4 成功（1.73s）；portal E2E 复测 **8/8 PASS**。
  - 内存：header `MemAvailable` 3.8 GiB（引擎预估 worst serving point 2.37 GiB > 2.0 GiB memguard 底线），
    worker 6.4 GiB，双 rank 无错误日志。
  - `adapter.py` 增补 `tensorfold:prefix_cache_{hits,queries}_total` → `vllm:prefix_cache_{hits,queries}_total`
    映射，portal 聚合命中率面板可正确读取 1214 缓存计数。
- **遗留提示**：`gb10` 的 `20261215-tf-ds41-1214` profile 存在相同默认行为，未来在 `gb10` 切换前需同样处理。

## 8. 事故：长会话触发 memguard 击杀 rank 0 致 portal 500（2026-12-16 10:17–10:28 +08）

- **现象**：用户报 `litellm.InternalServerError ... OpenAIException - Connection error. Model Group=FA-DeepSeek-V4.1-Flash-1214`（500）。
- **现场**：WG 隧道正常（握手 1–3s，ping 38ms），主机在线；header `dsv41-1214-exl3-tf` `Exited (137)`（19 分钟前），
  worker `Exited (70)`（`rank 0 closed the fate channel`）。
- **根因**：`memguard.log` 记录 `2026-12-16 01:58:37 UTC`（09:58:37 +08）`MemAvailable 1997 MiB (lowest 1975 MiB)
  was under the 2.0 GiB floor for 4 s ... killed container dsv41-1214-exl3-tf`。当时正在处理用户 **214,981-token**
  请求（前序日志已出现 `cache=none`、graph cache 降到 8 keys eager、MemAvailable 2.01–2.19 GiB）。原因是
  4 槽位 sessions 默认 `SESSION_RAM_MIB=256`（上限 1 GiB）逐渐填满 + graph cache 增长 + header 同居
  `dsv41-vision`（666 MiB）与 `dcgm-exporter`（494 MiB），长会话工作集触破底线。
- **处置（参考 `gb10` 的内存与监控标准）**：
  1. `scripts/local.sh` 增 `SESSION_RAM_MIB=64`、`VISION_ON_WORKER=1`（视觉迁 worker CX-7 `192.168.192.177:18950`）、
     `MEMGUARD_GIB=2.5`（对齐 `gb10` 1017/1214 profile；双机 memguard 已热加载为 2.5/1 GiB）。
     改前改后 `prepared_state()` 完全一致，不触发 `prepare.sh` 重建；备份在 header `~/fulander-bootstrap/backup-20261216-mem-hardening/`。
  2. `dcgm-exporter` 按 `gb10` 惯例保留开启（加固后 header 余量充足，无需关闭监控）。
  3. `PREPARE=0 bash ./start.sh restart`（333s 就绪，烟测通过）；`KV_SPLIT=1` 因当前 1214 镜像缺 `kvsplit` fatbin 未采用。
- **验证**：
  - 引擎预估 header worst serving point **2.37 → 4.83 GiB**；加载后 header `MemAvailable` **6.1 GiB**、worker 4.7 GiB。
  - 重启后用户 220K 会话自动从 NVMe 恢复 `183,328/220,275` 前缀继续；随后真实流量连续跑到 **234,594 tokens**，
    每轮 RAM 命中（`cached=232,368`）、TTFT 1.3–2.4s、82–117 tok/s，header `MemAvailable` 稳定 **4.9 GiB**、worker **3.6 GiB**。
  - 16.4K 跨重启缓存命中（`cached=16,368`，TTFT 0.28s）+ 4 路并发通过；worker 视觉二进制协议实测编码 PNG 成功；
    Portal E2E **8/8 PASS**；双机 memguard 2.5 GiB 下零击杀。

## 9. 多路并发巡检与 `67f7fe4` 升级（2026-12-16 11:00–11:12 +08）

- **巡检结论**：2–3 路并发（170K–234K 长会话 + 3 路 ~50K 冷启动）下，35 分钟零 500/零冷却/零 NCCL/CUDA 错误，
  `restore_fallbacks_total=0`；长会话缓存命中率 **98.3%–99.9%**、TTFT 1.3–2.4s；30 分钟峰值 `waiting=0`；
  GPU 96% util（header 81°C / worker 76°C），热降频计数 **0 µs**；swap 3s 采样 0 换页。
- **已热修（零推理停机）**：`adapter.py` 原用完成请求计数算 TPS，长生成期间 portal 显示 0.0 tok/s；改为
  `generation_tokens_total + generation_tokens_running` 计算输出 TPS、扣除 `prompt_tokens_cached_total` 计算真实
  prefill TPS，重启用户态 `llm-metrics-adapter` 后与引擎读数一致（53.96 vs 54.0 tok/s）。
- **worker 内存偏紧**：两路 ~50K 冷 prefill 叠加 176K 解码时，worker（含视觉 sidecar 1.4 GiB）`MemAvailable`
  跌至 2,356–2,553 MiB，多次触及 2.5 GiB memguard 底线（均恢复未击杀）。经用户批准将 `POOL_TOKENS` 调为
  **1,572,864（1.5M = 3×524288，2.62 GiB/rank）**，双机各释放 ~0.88 GiB。
- **并发会话升级碰撞**：11:08–11:09 另一会话将 `~/project/dsv41-1214-tf` 升级至 **`67f7fe4`**（含上游
  `52e2cee` 默认 1.5M pool、`1c2f611` 原生 `SESSION_SLOTS` 透传、`3722dee` 补丁 `0075 SharedFeedbackLost` /
  `0076 vision prefix cache`，新镜像 `9138fe74f19f`）。本会话 11:09:34 启动的 `start.sh restart` 读到对方写入中途的
  `local.sh`，在 step 1 AOT 阶段发现后立即中止（未以错误配置启动新容器）；随后核对 `67f7fe4` 双 rank `DRY_RUN`
  全部通过（`SESSION_SLOTS=1`、`SESSION_RAM_MIB=64`、`VISION_ON_WORKER=1`、`POOL_TOKENS=1572864`、镜像 `9138fe74f19f`），
  执行 `./start.sh restart` 构建镜像并上线。
- **`67f7fe4` 上线验收（11:56 +08）**：Docker 构建配 `~/.docker/config.json` 代理后前 12 步全命中缓存；权重加载
  327s 就绪；服务名 `DeepSeek-V4.1-Flash-1214-DERISKED` 兼容旧请求名，portal 零改动；16.4K 续算 TTFT 0.37s、
  4 路并发 1.74s、Portal E2E **8/8 PASS**；header `MemAvailable` **6.4 GiB**、worker **5.6 GiB**（较 2M pool 时的
  4.3 / 2.8 GiB 显著提升），双机 memguard 2.5 GiB 零告警。
