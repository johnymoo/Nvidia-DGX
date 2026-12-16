# Profile: 20261216-fulander-ds41-1214（fulander 集群 DS 1214 + 多槽位会话缓存修复）

## 定位

`fulander-gb10-header`（`192.168.88.200` / CX-7 `192.168.192.200`）+ `fulander-gb10-worker`
（`192.168.88.177` / CX-7 `192.168.192.177`）双机 TP2 推理，已接入 `vps-tencent-tokyo`
LLM-Portal，对外模型名 **`FA-DeepSeek-V4.1-Flash-1214`**（站点 `fulander-head`，WG `10.77.0.17`）。

- 配方：`~/project/dsv41-1214-tf` @ **`67f7fe4`**（2026-12-16 11:09 从 `f0e2a37` 升级；镜像 `tensorfold-dsv41:dsv41-mul1-tp2-9138fe74f19f`，补丁 0001–0076）
- 启动方式：上游 `./start.sh` / `./stop.sh`（本机当前未套 `gb10` 的 compose profile；`scripts/local.sh` 为本目录同名文件）
- 权重：`derisked` 变体（`Mia-AiLab/DeepSeek-V4.1-Flash-1214-DERISKED-EXL3-v3-2.9bpw@74ebd4e1`）
  + Engram `deepseek-ai/DeepSeek-V4.1-Flash-1214@1589ebaa` 分片 47/48
- 参数：`PORT=8890`、`CONTEXT=524288`、`POOL_TOKENS=2097152`、`PARALLEL=4`、`MASTER_PORT=29630`、
  单 CX-7 rail（`NCCL_RAILS=1`）、vision sidecar `127.0.0.1:18950`

## 修复：PARALLEL=4 下多轮缓存全部未命中（2026-12-16）

**现象**：portal 会话监控中 `FA-DeepSeek-V4.1-Flash-1214` 多轮请求（30K→35K tokens）缓存 Token 全部
「未命中」（`cached_tokens=0`），TTFT 随上下文从 12.0s 线性涨到 14.1s。

**根因**：引擎启动日志报
`warning(dsv41): sessions: off with 4 live slots (TF_DSV41_SESSION_SLOTS=1 opens them over every slot; the session-slots check has not run on hardware)`。
1214 引擎的多轮前缀续算由 sessions 存储提供；上游 `scripts/config.sh` 只透传了
`TF_DSV41_SESSIONS=1`，未透传 `TF_DSV41_SESSION_SLOTS`，导致 `--parallel > 1` 时 sessions 被关闭、
不保留任何 prompt state。`gb10` 备好的 `20261215-tf-ds41-1214` profile 亦存在同样默认行为。

**改动**（`apply-session-slots.py` / `session-slots.patch`）：
1. `scripts/config.sh` 的 `dsv41_engine_env()` 末尾增加：
   `[[ -z "${SESSION_SLOTS:-}" ]] || _out+=("TF_DSV41_SESSION_SLOTS=$SESSION_SLOTS")`
2. `scripts/local.sh` 增加 `SESSION_SLOTS=1`。

改前已用 `DRY_RUN=1 PREPARE=0 ./start.sh` 核对 rank 0 / rank 1 均带 `-e TF_DSV41_SESSION_SLOTS=1`。
原文件备份在 header `~/fulander-bootstrap/backup-20261216-session-slots/`。

### 验收结果（2026-12-16 08:32 +08，重启 327s 就绪）

- 启动日志：`info(dsv41): slots: 4 live, row windows of up to 64 rows, sessions on (every slot)`，
  `/v1/models` 的 `prompt_cache` 变为 `true`。
- 16.4K tokens 三轮续算（`verify_session_cache.py`，`thinking_budget=64`）：

  | 轮次 | prompt_tokens | cached_tokens | TTFT | 总耗时 |
  |---|---|---|---|---|
  | Turn 1（冷） | 16,377 | 0 | 5.76s | 6.24s |
  | Turn 2（续） | 16,405 | **16,368（99.8%）** | **0.34s** | 0.76s |
  | Turn 3（续） | 16,437 | **16,400（99.8%）** | **0.36s** | 0.92s |

- 4 路并发：4/4 `finish=stop`，总墙钟 1.73s；portal E2E 复测 **8/8 PASS**。
- 内存：header `MemAvailable` 3.8 GiB（开启 sessions 后 boot growth 3.40→3.84 GiB，引擎预估
  worst serving point 2.37 GiB，高于 2.0 GiB dip 底线），worker 6.4 GiB；memguard 无低内存事件；
  双 rank 日志无 fatal/NCCL/CUDA/OOM 错误。
- 指标适配器（`execution/fulander-portal/node-agent/adapter.py`）同步补充映射
  `tensorfold:prefix_cache_{hits,queries}_total` → `vllm:prefix_cache_{hits,queries}_total`，
  使 portal 控制台聚合命中率面板在 1214 引擎下也能正确显示。

**注意**：上游将 `TF_DSV41_SESSION_SLOTS=1` 标为实验开关（*"the session-slots check has not run on hardware"*）。
默认 `SESSION_RAM_MIB=256` 在 4 槽位下常驻上限达 1 GiB，长会话会挤占 header 内存——必须配合下方内存加固使用。

## 事故与内存加固（2026-12-16 10:00–10:28 +08）

**事故**：09:58:37（UTC 01:58:37）用户 ~215K-token 会话续算时，header `MemAvailable` 跌破 2.0 GiB
memguard 底线（最低 1,975 MiB 持续 4s），memguard 保护性 `docker kill` rank 0（`Exited 137`），rank 1 随后
`PeerClosed`（`Exited 70`），portal 报 `litellm.InternalServerError ... Connection error`（500）。

**根因**：4 槽位 sessions 常驻内存（默认 `SESSION_RAM_MIB=256` × 4 = 1 GiB）随长会话逐渐填满，叠加 CUDA
graph 缓存增长（96 keys）及 header 上的 `dsv41-vision`（666 MiB）与 `dcgm-exporter`（494 MiB），header
余量从开机 3.8 GiB 一路降到 2.01–2.19 GiB（日志出现 `cache=none` 与 graph cache eager 降级），215K 请求处理时触底。

**加固与 gb10 对齐**（备份在 header `~/fulander-bootstrap/backup-20261216-mem-hardening/`；已核对
`prepared_state()` 前后逐字节一致，不触发 `prepare.sh` 重建）：
1. `scripts/local.sh`：
   - `SESSION_RAM_MIB=64`（4 槽位常驻上限 1 GiB → 256 MiB，与 gb10 1017 的 256 MiB prompt-cache 表预算一致；
     溢出状态落本机 NVMe `/sessions` 64 GiB，重启后仍可恢复）；
   - `VISION_ON_WORKER=1`（上游 `f0e2a37` 原生支持，视觉 sidecar 迁到 worker，绑定 CX-7 `192.168.192.177:18950`，
     header 省 ~666 MiB）；
   - `MEMGUARD_GIB=2.5`（对齐 `gb10` 1017/1214 profile 的软底线 2.5 GiB / 硬底线 1 GiB，替代上游默认 2.0 GiB；
     已热加载到双机运行中的 memguard，无需重启推理）。
2. `dcgm-exporter` 按 `gb10` 惯例**保留运行**（最初为应急停过一次，确认余量充足后已 `docker compose up -d dcgm-exporter` 恢复）。
   - 备注：1214 的 `KV_SPLIT=1`（对应 1017 的 `KV_SHARD=1`）在当前镜像 `c2340e605303` 中未编 `kvsplit` fatbin
     （缺 `HISTORY`/`DEDUP` kernel），不可直接开启；保持 `KV_SPLIT=0` + 2M pool（3.50 GiB/rank）。

**加固后验收**：
- 引擎预估 header **worst serving point 2.37 → 4.83 GiB**（boot growth 3.84 → 3.40 GiB）。
- 真实用户 224K→234.6K 连续多轮（`dcgm-exporter` 开启、memguard 2.5 GiB）：每轮 `cached≈232K`（RAM 命中），
  TTFT 1.3–2.4s，decode 82–117 tok/s；header `MemAvailable` **4.9 GiB**，worker **3.6 GiB**，memguard 零告警。
- 跨重启 NVMe 恢复验证：重启后首个 220K 请求从 NVMe 恢复 `183,328 / 220,275` token；16.4K 探针跨重启仍命中 `cached=16,368`。
- worker 视觉 sidecar CX-7 二进制协议实测：64×64 PNG 编码 `ok=True`（184 rows，1.88 MB 张量，1.0s）。
- Portal E2E 复测 **8/8 PASS**。
- 空闲窗口长上下文压测脚本：`verify_long_context.py`（运行前需确认 `:8890/health` 的 `live.connections == 0`）。

## 并发巡检与 67f7fe4 升级（2026-12-16 11:00–11:12 +08）

**并发巡检结论**（2–3 路并发、170K–234K 长会话 + 3 路 ~50K 冷启动）：
- 健康项：35 分钟零 500/零冷却/零 NCCL/CUDA 错误，`restore_fallbacks_total=0`；长会话缓存命中率 **98.3%–99.9%**、
  TTFT 1.3–2.4s；30 分钟峰值排队 `waiting=0`；GPU 96% util（header 81°C / worker 76°C），**热降频计数 0 µs**；
  swap 3s 采样 0 换页。
- 发现 1（监控显示 bug，已热修）：`adapter.py` 原先用完成请求计数算 TPS，50–80s 长生成期间 portal 显示 0.0 tok/s。
  已改为 `generation_tokens_total + generation_tokens_running`（单调总生成数）计算输出 TPS，并用
  `prompt_tokens_cached_total` 扣除缓存命中计算真实 prefill TPS；仅重启用户态 `llm-metrics-adapter`，实测与引擎读数一致（53.96 vs 54.0）。
- 发现 2（worker 内存偏紧）：两路 ~50K 冷 prefill 叠加 176K 解码时，worker `MemAvailable` 跌至 **2,356–2,553 MiB**
  （视觉 sidecar 在 worker 占 1.4 GiB），多次触及 2.5 GiB memguard 底线（均恢复未击杀）。
- 处置：`POOL_TOKENS` 调为 **1,572,864（1.5M = 3×524288，2.62 GiB/rank）**，双机各释放 ~0.88 GiB。

**并发升级碰撞与 `67f7fe4`**：
- 11:08–11:09 另一会话将 `~/project/dsv41-1214-tf` 升级到 `67f7fe4` 并重写 `local.sh`；本会话 11:09:34 的
  `start.sh restart` 读到了写入中途的 `local.sh`（缺 `SESSION_SLOTS`/`SESSION_RAM_MIB`/`VISION_ON_WORKER`），
  在 step 1 AOT 阶段被发现后立即中止（旧容器已停、新容器未起，未以错误配置上线）。
- `67f7fe4` 已原生包含：`52e2cee`（默认 `POOL_TOKENS=1572864`）、`1c2f611`（原生透传 `SESSION_SLOTS`，本地
  `config.sh` 补丁已被上游收编，旧 diff 存于 header `~/project/dsv41-1214-tf.config.sh.session-slots.diff`）、
  `3722dee`（引擎补丁 **0075 SharedFeedbackLost #163** 与 **0076 vision prefix cache #169**）、`67f7fe4`（`DERISKED=0|1`）。
- 已核对 `67f7fe4` 双 rank `DRY_RUN`：`SESSION_SLOTS=1` + `SESSION_RAM_MIB=64` + `VISION_ON_WORKER=1` +
  `POOL_TOKENS=1572864` + 镜像 `9138fe74f19f`，执行 `./start.sh restart` 构建部署。
- **构建代理**：Docker 构建第 9 步直连 GitHub Releases 仅 ~700 B/s 卡死，已在 header `~/.docker/config.json`
  配置 `proxies.default`（`http://192.168.88.2:7890`，0600，不影响内网段）；前 12 步编译全部命中缓存，第 9 步 27s 完成。
- **`67f7fe4` 上线验收（2026-12-16 11:56 +08，全部通过）**：
  - 权重加载 327s 就绪，烟测通过；服务名变为 `DeepSeek-V4.1-Flash-1214-DERISKED`，**实测兼容旧请求名
    `DeepSeek-V4.1-Flash-1214`**，LiteLLM 与 portal 端点 `FA-DeepSeek-V4.1-Flash-1214` 零改动。
  - `slots: 4 live ... sessions on (every slot)`；1.5M pool = 2.62 GiB/rank；双机 memguard 2.5/1 GiB。
  - 16.4K 三轮续算：Turn 1 冷启 5.79s → Turn 2 `cached=16,368` / TTFT **0.37s** → Turn 3 `cached=16,400` / TTFT **0.36s**；
    4 路并发 1.74s；Portal E2E **8/8 PASS**（验收脚本上游 ID 断言已同步为 `DeepSeek-V4.1-Flash-1214-DERISKED`）。
  - **内存余量（含 `dcgm-exporter` 与 worker 视觉）**：header `MemAvailable` **6.4 GiB**（优化前 4.3 GiB）、
    worker **5.6 GiB**（优化前 2.8 GiB，翻倍以上）；双 rank 无错误日志，memguard 零告警。

## 运维命令（在 `fulander-gb10-header` 上执行）

```bash
cd ~/project/dsv41-1214-tf

# 启动 / 重启 / 停止（重启前先看 :8890/health 的 live.connections）
curl -s http://127.0.0.1:8890/health
PREPARE=0 bash ./start.sh restart
bash ./stop.sh

# 验证多轮缓存与 4 路并发
python3 verify_session_cache.py http://127.0.0.1:8890/v1

# 回滚 SESSION_SLOTS=1（恢复改前 config.sh / local.sh 并重启）
cp -a ~/fulander-bootstrap/backup-20261216-session-slots/{config.sh,local.sh} scripts/
PREPARE=0 bash ./start.sh restart
```

Portal 侧接入与验收见 `planning/03-core/12-fulander-gb10-runbook.md` §5 与
`planning/02-working/2026-12-16-fulander-portal-onboarding.md`。

## 2026-12-16 视觉 sidecar 调优与主机清理（与 gb10 同步）

- 配方 `67f7fe4` 上本地应用上游 **PR #201**（`VISION_MALLOC_TUNING=1`：只给 sidecar 传 `MALLOC_ARENA_MAX=2`、
  `MALLOC_MMAP_THRESHOLD_=131072`、`MALLOC_TRIM_THRESHOLD_=131072`）与 **PR #206**（`VISION_CACHE_MIB=256`：按图片 sha256 的 CPU LRU 嵌入缓存）。
  补丁文件在 `execution/llm-profiles/20261215-tf-ds41-1214/recipe-patches/`；#206 的 README / local.sh.example 与一行 dry-run 日志因上下文偏移手工合入。
  `local.sh` 新增两行（见本目录 `local.sh`）。
- 生效方式：只在 worker 上重建 `dsv41-vision` 容器（参数与 `start.sh` 一致），**引擎未重启**；下次 `start.sh restart` 自动带上。
  验证：同一张图第二次 `686 ms → 1 ms (cached)`，回答一致。
- 两台主机按 gb10 现状清理：停用 multipathd（.service/.socket）、ModemManager、avahi-daemon（.service/.socket）、cups（.service/.socket/.path）、
  cups-browsed，mask fwupd（含 refresh timer）；用户服务 mask pipewire（含 -pulse 与 socket）、wireplumber、filter-chain、gvfs-daemon、
  snapd-desktop-integration。保留 `llm-metrics-adapter`（header 用户服务）与 snapd。Wi-Fi 此前已关。
- 当时预测最坏点：rank 0 4.88 GiB、rank 1 4.21 GiB（memguard 2.5）；worker 空闲 MemAvailable 约 3.9 GiB，是两台中较紧的一台。

## 2026-12-17 00:08–00:28 上游 PR #189（0081 含图前缀缓存）

- 配方 `zig/patches-upstream/` 加入 `0081-dsv41-0081-image-prompt-cache.patch`，镜像 hash 变为 `132e8c093f4e`。
- **复用 gb10 的成果**：镜像直接用 gb10 构建好的（`docker save | load`，在停服前传完），不在 fulander 构建；
  `start.sh restart` 时 prepare 判定镜像已存在、两台一致，跳过构建与传输。AOT cubin 用 `--have` 增量补编，结果 `compiled: 0`。
- 停服 19.5 分钟，几乎全部花在 `aot-needs` 枚举上（每个 rank 约 6 分钟，脚本每次都会重跑）。
- 预测最坏点：header **5.57 GiB** / worker **4.18 GiB**（memguard 2.5）；加载后可用 7.3 / 6.1 GiB。vision 仍在 worker，带 malloc 调优。
- 含图缓存验证（`execution/llm-profiles/20261215-tf-ds41-1214/bench/imgcache_check.py`）：追加轮 cached 51,040/51,079，首字 19.2 s → 0.4 s；
  反例换图 cached 0；暗号 4/4 正确。
- 回滚：删掉该补丁后 `bash ./start.sh restart`（旧镜像 `9138fe74f19f` 仍在两台）。
