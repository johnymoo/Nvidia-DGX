# GLM-5.3-Flash-NVFP4 并发优化验证计划（2026-09-25）

Status: planned 2026-09-25，待用户开窗。依据：`2026-09-25-glm53-nvfp4-bottleneck-analysis.md`
（纯被动观测：decode 占 inference 94%、ms/iter 随并发线性增长、隐含 ~235 GB/s/rank
带宽拟合、MTP 接受率回归为真）+ 2026-09-25 上游调研（eugr/spark-vllm-docker、
vLLM 官方 DGX Spark 口径、spec-decode 批量行为社区共识）。
规则沿用 `planning/03-core/11-gb10-config-ab-ledger.md`：**每次 boot 恰好一个变量**、
baseline/treatment 同窗、采纳门槛 = 目标 decode KPI ≥5% 改善且无其他主 KPI 回退 >3%、
recipe 备份名记录、stop/start（非 restart）。

## 0. 已完成的前置操作（2026-09-25，均已验证）

1. **sing-box/xray 彻底关闭 + 启动来源查明**
   - 启动者：`update-vpn-ip.timer`（**每 5 分钟**）→ `/usr/local/bin/proxy-sub-update.sh`
     （2026-06 遗留的 VPN 订阅更新自动化）。脚本检测到订阅服务器 IP 轮换 →
     `systemctl restart xray + sing-box`；restart 语义把 09-19 起 disabled 的服务**拉活**。
     09-24 22:36:52 / 22:46:24 两次活跃 = 两轮 IP 轮换；09-19 trim 只停了服务、漏了这个 timer。
     无 SSH 登录、root 无 crontab，纯 timer 自动化所为（journal 证据在 journalctl -u sing-box）。
   - 处置：5 个 unit（sing-box / xray / update-vpn-ip.service / update-vpn-ip.timer /
     dns-proxy.service）unit 文件挪至 `gb10:/etc/systemd/system/disabled-20260925-proxy-stack/`
     并全部 mask（→/dev/null 符号链接）。服务已停、tun0 消失、0 个相关 timer 残留。
     gb10-2 无此栈（not-found）。恢复 = 文件移回 + daemon-reload + unmask。
   - 附带收益：head 内存小幅释放；NTP/DNS 不再被 TUN 劫持（journal 显示 22:36–22:44
     NTP 请求被 TUN 吞掉超时）。
2. **RoCE 修复已入 recipe（下次 boot 生效）**：`~/glm53-nvfp4-eval/spark-vllm-docker/
   recipes/glm-5.3-flash.yaml` env 第 45 行加 `B12X_ROCE_HCA: "rocep1s0f0"`；
   备份 `/tmp/recipe-backup-glm53-20260925.yaml`。作用：RoCEnante 的 HCA 选择不再继承
   `NCCL_IB_HCA` 双口（twin 口 enP2p1s0f0np0 仅 IPv6 link-local → GID 3 全零 →
   `ibv_modify_qp(RTR): No data available` → 整个后端投票降级 NCCL；偶尔在坏路径上
   起成功 → 09-23 15:57 `RoCE proxy failed: RDMA write to rank 1 failed` 崩溃）。
   NCCL 本身仍用双口不受影响。
3. **x570 代理路线开通**（模型下载备用）：HTTP `192.168.88.75:10808` /
   SOCKS5 `192.168.88.75:10809`（mihomo，allow-lan），gb10 实测双路 200。已录入 AGENTS.md。

## 1. 目标（按生产画像量化）

生产基线（09-23 boot，35h / 1,494 请求）：prompt 均值 96k、前缀命中 96%、
decode 占 inference 时间 94%、TPOT 42ms（~24 tok/s/流）、MTP 接受率 48.5%
（条件接受恒 ~75%）、3 路并发 ms/iter 179–200、聚合 gen tok/s 35–75。

| # | 目标 | 判定 |
|---|---|---|
| G1 | MTP 接受率回归定位并修复 | count-1-200（temp 0、thinking off）三连接受长度回到 0.9 级（旧参数基线 0.9056）；或确证与 MNBT 无关 → 归因引擎层，记录后关闭该线 |
| G2 | 并发聚合吞吐 | 生产接受率画像下 c3–c4 聚合 gen tok/s 相对同窗基线 **+10–20%**（adaptive-k/每-batch k 表模型推算；低接受段 +15–22%） |
| G3 | RoCEnante 确定性 | 连续 ≥2 次 boot 行出现 `Using RoCEnante ... hcas=rocep1s0f0`；收尾 soak（≥30 min）无 `RoCE collective ... timed out`、无 `RDMA write failed` |
| G4 | ~~截断浪费归因~~ **已关闭（2026-09-25 当日）** | 已归因：litellm SpendLogs 显示 246 请求 max_tokens=4096 全部来自 `x570-opencode-memory` key（opencode 记忆系统），另 8 个零头来自 dsh-MBA/dsh-310p-2；服务已关，无需引擎侧动作 |

非目标：prefill 吞吐（96% 前缀命中已摊掉，占 6% 时间）；max_num_seqs 4→6+
（带宽已饱和，bottleneck §6 明确暂不建议，排队仅 10.3% 窗口、queue p99 ≤60s 可接受）。

> **执行方式（用户 2026-09-25 指示）**：B1→B4 顺序执行，**中途不恢复生产配置**；
> B3 基底取 B1/B2 中 decode KPI 胜者；全部完成后按结果推荐并激活最终 profile。
> 启动一律走 `gb10:~/project/LLM/profiles/<name>/active-profile.sh`（互斥机制，
> 见 `2026-09-25-gb10-llm-profile-mechanism.md`）。执行结果记录于该文档 §2–§5。

## 2. Boot 序（每 boot 一个变量；recipe diff = 变量记录）

| Boot | 变量（recipe diff） | 度量 | 门槛 / 回滚 |
|---|---|---|---|
| **B1** | 无功能变量（RoCE env 已在 recipe 中，随本 boot 首次生效）= **新基线** | boot 行（G3 第一证）+ bench_decode c1 + bench_concurrent c2/c4 + count-1-200 SSE 计步三连 + free -g | boot 行含 `hcas=rocep1s0f0`；全套数字入台账作为 B1 基线。回滚：去 env 行重启 |
| **B2** | `max_num_batched_tokens` 4096→2048（P1/G1 主假设） | count-1-200 三连（**B1 同窗**）+ bench_decode + bench_concurrent | 接受长度回 0.9 级 → G1 达成，保留；不回 → 还原 4096，回归归因引擎层（记录：同 revision 同镜像仅 MNBT/KV/ctx/util 差异）。prefill 预期 −10%（6% 时间占比，接受） |
| **B3** | `adaptive_speculative_tokens_window: 32` + 每-batch 表 `[[1,1,5],[2,4,3]]`（P2/G2） | bench_concurrent c1/c2/c4（聚合 gen tok/s 为主 KPI）+ 生产画像 ms/iter vs running 复测 | c3–c4 聚合 +10–20% 且 c1 不回退 >3% → 采纳。**看 boot 日志 CUDA graph 模式**：变长 k 若使 FULL decode graph 退回 PIECEWISE 且 c1 明显回退 → 去 per-batch 表只留 window 再测一次；仍不行则放弃本项 |
| **B4** | 无新变量 = 收尾 soak + G3 第二证 | ≥30 min 有界 soak（菜单级负载 + 1 长会话），盯 RoCE collective timeout / RDMA write failed / ms/iter 稳态 | 采纳态配置（B2/B3 的胜出组合） soak 通过 → 本计划关闭，台账记终态行 |

并行零-boot 任务 **P4/G4**：relay/portal 侧（x570 hermes、gb10 llm-portal）日志找
max_tokens≤5000 的 250 请求来源；任何窗口都可做，与 boot 序无交互。

## 3. 度量方法（防污染，沿用 bottleneck §4）

- **接受率**：流式请求按 SSE 非空 delta 数计步，`tok/step − 1` = 单请求接受长度；
  count-1-200（temp 0、thinking off）三连，不用并发流量下的 metrics 接受率做小数结论。
- bench 套件：`execution/glm53-eval/`（bench_decode / bench_concurrent / prefill 阶梯
  仅在需要时）。metrics 差分 5s 粒度记 ms/iter vs running。
- 生产对照：窗口前后各取一次累计逐位接受率（`/metrics` SpecDecoding 行）做方向性印证。
- 台账：每 boot 一行写入 `planning/03-core/11-gb10-config-ab-ledger.md`（该表原为 DS
  服务设计，GLM 复用列名：Change 列记 recipe diff；注释标明 GLM-NVFP4 栈）。
- Boot 前置检查：`free -g` MemAvailable ≥1G（代理栈关闭后基线 ~1.4G+）；两节点
  `docker ps` 只有 `vllm_node` + 监控容器。

## 4. 风险与总回滚

- P2 变长 k 与 FULL decode CUDA graph（按 1+k 捕获）的交互未核实（bottleneck §2 已标注）——
  B3 的 boot 日志检查是硬门槛，退 PIECEWISE 且 decode 回退即降档重测。
- P3（RoCEnante 确定性走主口）新失败模式：soak 盯 `RoCE collective timed out`；
  恶化即去 `B12X_ROCE_HCA` 回 NCCL 路径，但需记录崩溃不确定性仍存在（09-23 签名）。
- 内存：MNBT 2048 与 adaptive-k 均不增稳态占用；B1 起每 boot 记 MemAvailable。
- **总回滚**：`cp /tmp/recipe-backup-glm53-20260925.yaml recipes/glm-5.3-flash.yaml`
  + `run-recipe.sh` 原地 stop/start（回滚后 = 09-21 终态生产配置）。

## 5. 后备变量（本次未排期，勿混入 B1–B4）

依 2026-09-25 上游调研，按触发条件启用：

- `--async-scheduling`：现网 cmdline 未含；9/20 dev 构建是否默认开启未核实 →
  B1 boot 日志顺带确认，若未开启列入下一窗口。
- cudagraph 捕获集（eugr 调优命令用 `max-cudagraph-capture-size 48` +
  `cudagraph_mode FULL_AND_PIECEWISE`）：仅当 B3 日志显示捕获覆盖不足时启用。
- no-ray 模式：上游称多数模型略快 + 省内存；本栈为 ray 集群模式 → 独立窗口单变量。
- B12X/flashinfer autotune（现网显式 `--no-enable-flashinfer-autotune`，上游 09-17
  re-enable）：G1 若归因引擎层后可做单变量 A/B（boot 会显著变慢）。
- 拉新 nightly 镜像（eugr clone a33f4b5 落后 5 commits：7ce5946 b12x integrity patch、
  00837c8 earlyoom）：稳健性，建议随下一个计划内维护窗口顺带，不与性能 A/B 混窗。

## 6. 窗口节奏（按 09-21 实测：boot ~6 min + bench ~25 min）

B1 → B2 → B3 → B4 连续窗口约 3.5–4h（含度量）；P4 零窗口。全程 DS/GLM 共用
:8890 端口现状不变，窗口期生产流量中断，需用户开窗（同 09-21 惯例）。
证据目录：`execution/glm53-eval/results/concurrency-20260925*/`（head 侧同路径）。
