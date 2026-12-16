# GLM-5.3-Flash-NVFP4 生产瓶颈分析（2026-09-25，纯被动观测）

证据来源（全部只读，未发请求、未改配置、未重启）：
- head `/metrics` 累计值（本次 boot = 09-23 16:03 UTC 起 ~35h，1,494 请求）
- 09-25 10:54–10:59（本地时间）5s 间隔 metrics 差分，恰逢 1–4 路并发
- `/tmp/nvfp4-serve.log` 的 EngineStats / SpecDecoding 行、boot 段
- 两台 `top -H`、`nvidia-smi`、`/sys/class/infiniband/*/counters`
- 容器内 vLLM/b12x 源码（`b12x_roce_all_reduce.py`、`b12x/comm/roce/`、
  `config/speculative.py`、`v1/spec_decode/dynamic/acceptance_length.py`）

## 1. 负载画像（35h 累计）

| 指标 | 值 |
|---|---|
| prompt 均值 | 96k tok；prefix 命中 **96.0%**（138.9M/144.6M），未命中均值 3.8k |
| 请求耗时构成（均值） | queue 2.7s + prefill 2.6s + **decode 43.8s（占 inference 94%）** |
| 输出 | 均值 1,157 tok；TPOT 均值 42ms（~24 tok/s/请求） |
| MTP | 接受率 48.5%，平均接受长度 3.43；逐位 0.789/0.598/0.447/0.336/0.254（条件接受恒 ~75%） |
| 排队 | 10.3% 的忙碌 10s 窗口 waiting>0；queue p99 ≤60s（max_num_seqs=4） |
| 截断 | finished_reason=length **254/1,494（17%）**；max_tokens≤5000 的请求 250 个（疑同一客户端 ~4k 上限，全部来源 10.78.0.1 无法区分） |

结论：**端到端时间几乎全在 decode**，prefill 已被 96% 前缀命中摊掉。

## 2. 瓶颈：并发 decode 时 MoE 专家权重带宽（被投机验证放大）

实测每步耗时随并发线性增长（同一 boot、同一窗口）：

| running | ms/iter | 聚合 gen tok/s |
|---|---|---|
| 1 | ~102 | 25–49 |
| 2 | 157–179 | 29–42 |
| 3 | 179–200 | 35–47（高接受段 57–75） |

- GPU util 95%（两 rank），功耗仅 ~35W、SM 2.46–2.52GHz、无 throttle → 忙但非算力受限。
- CPU：EngineCore/Worker 线程各 ~100% 为忙轮询，GPU 95% busy 说明不是 CPU 瓶颈。
- 机理：288 专家 top-8，每请求每步验证 k+1=6 token，6 token 独立路由约触及
  45 个不同专家/层；3 路 18 token 约 115 个/层。每专家每 rank 7.08MB（NVFP4）×42 层。
- 两点拟合 `iter = F0 + 2.5ms·k + c·U(b·(k+1))`：c=1.26ms/专家槽 → **隐含 ~235 GB/s/rank**
  （GB10 峰值 273 GB/s，物理上自洽），F0≈32ms。
- 生产接受率下 3 路并发每步 18 个验证 token 仅 ~10 个被接受，被拒 token 仍要读专家权重。

模型推算（独立路由假设，真实路由有相关性 → 实际收益可能偏小，**须 A/B**）：

| 接受率画像 | 最优 k | 相对 k=5 聚合吞吐 |
|---|---|---|
| 生产 35h 均值 | 2–3 | b=1 +7%，b=3–4 +10% |
| 本窗口低接受段 | 1–2 | +15–22% |
| 代码/结构化高接受 | 5 | k=3 仅 −3~5% |

fork 已内置两个开关（MTP 可用，源码核实）：
- `adaptive_speculative_tokens_window`：按窗口平均接受长度调 k，目标
  `floor(mean_accepted + 1.5)`，降立即降、升每窗 +1，上限 num_speculative_tokens。
- `num_speculative_tokens_per_batch_size`：`[[1,1,5],[2,4,3]]` 式按 batch 定 k；可与上者叠加。
- 另：`enable_adaptive_verification` **仅 DSpark**，MTP 不可用。
- 未核实风险：变长 k 与 FULL decode CUDA graph（按 1+k 捕获）的交互，可能退回 PIECEWISE。

## 3. RoCEnante（b12x RoCE all-reduce）每次 boot 都初始化失败 → 全程 NCCL

- boot 行：`RoCEnante initialization failed: ... ibv_modify_qp(RTR): No data available`，
  随后 `Using ['PYNCCL'] all-reduce backends`。`nvfp4-launch.log`/`upstream-v5`/`serve` 三次 boot 全同。
- 根因：RoCEnante 的 HCA 选择读 `B12X_ROCE_HCA` 否则 `NCCL_IB_HCA`（=`rocep1s0f0,roceP2p1s0f0`），
  GID index 默认 3；twin `enP2p1s0f0np0` 两台都只有 IPv6 link-local、无 IPv4 → GID 3 全零
  → RTR 解析失败 ENODATA → 整个后端投票降级。
- 09-23 15:57 崩溃签名 `RoCE proxy failed: RDMA write to rank 1 failed`（源自
  `roce_oneshot.py:check_health`）说明那次 RoCEnante **初始化成功过**——twin 的 GID 3 可能
  短暂存在。即：当前配置下 RoCEnante 是**不确定**的，平时静默降级，偶尔在坏路径上起来并打挂引擎。
- 顺带：twin netdev MTU 1500 → RoCE active_mtu 1024（主口 9000/4096）。实测 147k 冷 prefill
  期间 NCCL 两口各 ~800 MB/s 双向，twin 包均长 1.07KB vs 主口 3.4KB；prefill 算力受限，此项不是瓶颈。
- 修复选项：recipe env 加 `B12X_ROCE_HCA=rocep1s0f0`（只影响 RoCEnante，NCCL 仍用双口），
  使其确定性地走有 IPv4 GID 的主口。收益估计：每步 ~110 次小 collective × 每次省 15–30µs
  ≈ 2–3ms/步（单路 ~2–3%）；主要价值是**消除不确定的崩溃路径**。需验证 boot 行出现
  `Using RoCEnante ... hcas=rocep1s0f0` 且 soak 无 `RoCE collective ... timed out`。

## 4. 仍悬而未决：MTP 接受率回归（09-21 已记录，本次未复测）

- 09-21 upstream 参数 boot 的 count-1-200（temp 0，thinking off）：接受率 0.41–0.51，
  **同 prompt 三次结果不同**；旧参数 boot 三次恒为 0.9056。
- 本次核对：该组数据 drafts+accepted = 199–200 = completion tokens，**无并发污染，回归为真**。
- temp 0 下不确定 → 疑读到未初始化/错位缓冲，而非数值噪声。旧/新差异仅 MNBT 2048→4096、
  KV 6→8G、max_len 350k→500k、util 0.88→0.87（同 revision a608241、同镜像）。
- 生产日志里部分窗口逐位接受 0.97/0.97/0.96…，说明 drafter 并非全坏，可能是间歇性。
- 无污染测法（供维护窗口用）：流式请求按 SSE 非空 delta 数计步，`tok/step − 1` 即单请求接受长度，
  不受其他并发流量影响（未在生产执行，用户未授权）。

## 5. 其他观察

- eugr 上游比我们的克隆（a33f4b5, 09-18）多 5 个提交，其中 `7ce5946 b12x integrity patch`：
  中断启动后 CuTe 编译缓存损坏会导致下次启动失败（需重建镜像，首次会重编译）；
  `00837c8` 加 earlyoom 支持。均为稳健性，非性能。
- gb10 上 `sing-box.service`、`xray.service` 自 09-24 22:46 起 **active**（enabled=disabled，
  非开机自启，疑手动拉起），与 09-19 策略"已停用"不符；head MemAvailable 仅 ~1.4G。未处理。

## 6. 建议与验证顺序（每次一个变量，按 11-gb10-config-ab-ledger 规则）

| 优先 | 变更 | 预期 | 风险/验证 |
|---|---|---|---|
| P1 | MNBT 4096→2048 单变量 | 若接受率回到 0.9 级：decode +20–30%（全负载）；prefill 约 −10%（仅占 6% 时间）；prefill 期间并发 decode 卡顿减半 | count-200 SSE 计步 + bench_decode + 生产 35h 逐位接受对比 |
| P2 | `adaptive_speculative_tokens_window`（如 32）± per-batch 表 | 并发聚合 +7–20%（模型值） | 看 boot 日志 CUDA graph 模式；bench_concurrent c1/c2/c4 |
| P3 | `B12X_ROCE_HCA=rocep1s0f0` | 单路 ~2–3%；消除 09-23 类崩溃不确定性 | boot 行确认 + 有界 soak |
| P4 | 查 17% length 截断的客户端 max_tokens | 可能省下大量无效 decode（~250 请求 × 数千 token） | relay/portal 侧日志 |
| P5 | 重建镜像带 cache-integrity patch | 稳健性 | 首次重编译耗时 |
| — | max_num_seqs 4→6 | 排队↓、单请求更慢、聚合↑ | 带宽已饱和，收益有限，暂不建议 |

## 7. 复测（09-25 17:10–17:15，boot 08:00 UTC 起 ~70min，仍纯被动）

本次 boot 相对上一版的变更（gb10 `recipes/glm-5.3-flash.yaml`，备份 `/tmp/recipe-backup-glm53-20260925.yaml`）：
- `speculative_config` 加 `adaptive_speculative_tokens_window: 32` + `num_speculative_tokens_per_batch_size: [[1,1,5],[2,4,3]]`
- env `B12X_ROCE_HCA=rocep1s0f0` → boot 行 `Using RoCEnante ... hcas=rocep1s0f0`、`RoCEnante all-reduce is live`，
  tp 组后端 `['B12X_ROCENANTE','PYNCCL']`；70min 内无 `timed out`/`proxy failed`
- `--revision` 钉 a608241（原来靠默认）；MNBT 仍 4096（P1 未做）
- 注意：一次 boot 改了两个性能变量（违反 ledger 单变量规则），但 decode 步时与 k 的带宽模型吻合到 ~2ms，
  RoCEnante 的独立贡献（预期 ≤2–3ms）不可分离
- workspace `execution/nvfp4-deploy/glm-5.3-flash.yaml` 与 03-core runbook **尚未同步**这两项

### 纯 decode 步时（`/tmp/decode_windows.py`：prompt=0、running 不变、KV 增量 <0.2pp 的 10s 窗口）

| running | 旧 boot（upstream-v5.log，k=5，NCCL） | 新 boot | 带宽模型预测 |
|---|---|---|---|
| 1 | 103 ms（n=1808） | 80 ms（n=9；5s 实时采样 71–86） | k=3: 78 ms |
| 2 | 156 ms（n=157） | 99 ms（n=8，平均 k 2.34） | 100 ms |
| 3 | 192 ms（n=3） | 147 ms（n=2，样本不足） | 122 ms |

### 每步产出与净收益

- 累计：drafts 16,804、draft tokens 45,103（平均 k 2.68；k=2 41% / k=3 53% / k≥4 仅 6%）、
  accepted 28,741 → **2.71 tok/step**（旧 35h k=5 为 3.43）。接受率 63.7% 是因为少起草了尾部低概率位置，不可与旧 48.5% 直接比。
- drafter 质量未变：恒起草的 pos0/pos1 = 0.779/0.594（旧 35h 0.789/0.598）→ 当前负载下若仍 k=5 约 3.40 tok/step。
- 单请求 decode 速度（同一 drafter 口径）：b=1 33.0 → ~34 tok/s（**≈+3%，基本持平**）；
  b=2 21.8 → 24.3–25.4 tok/s（**+11~17%**）；b=3 样本不足。
- 自适应 k 目标 `floor(mean_accepted+1.5)` 受当前 k 截断：k=3 时需逐位 ≥~0.93 才升到 4，
  所以 `[1,1,5]` 实际大多跑 k=3/2；当前负载模型最优即 2–3，暂不构成问题。
- b=3 实测 147ms 比模型高 25ms：boot 有 658 条 `exact-M regimes for (3,5,9,10,20) were not declared ... capacity regime`
  （M=b·(k+1)，b=3,k=2 → M=9），且 cudagraph_capture_sizes 少了 12（旧有）。待更多 3 路样本再判断。

### 本时段负载已转为 prefill 主导

- 174 请求：prompt 均值 ~54k、prefix 命中 87.8%（每请求未命中 ~6.6k）、输出均值 ~280 tok；无排队（waiting>0 为 0 窗口）。
- 忙碌窗口分类（`/tmp/stall_windows.py`）：纯 decode **24%**、prefill 与并发 decode 重叠 **48%**、单 prefill 27%
  （旧 boot 纯 decode 57%）。重叠窗口里 decode 单请求 p50 11.6 tok/s、p10 1.4 tok/s。
- 例：09:06:53–09:08:13 一个 144k prompt 冷 prefill ~90s，另一路 decode 压到 2.3–2.8 tok/s 共 80s（MNBT 4096 每步 ~1.25s）。
- 深上下文（~130k）未命中尾部 prefill 实测 1.1–1.9k tok/s → agent 每轮 TTFT 2.5–10s；prefill 时间占 inference 24%（旧 6%）。
- **前缀命中粒度 = 4608 token**：`prefix_cache_hits_total` 8,308,224 = 1803×4608（整块）；块大小由
  `Setting attention block size to 4608 ... >= mamba page size` 决定。每请求平均约半块（~2.3k）已见前缀要重算，
  估计占未命中 prefill 的 ~1/3（上界估计）、每轮 TTFT ~1.5s。降块大小只能动每 token KV 字节或 mamba 状态字节
  （如 KV bf16 → 块约 2304、池减半），需研究，不直接建议。
- `finished_reason=length` 60/174：同期 max_tokens ≤500 的请求 62 个（≤10 的 12 个），应是有意的短调用，P4 降级。

### 修订后的优先级

| 优先 | 项 | 说明 |
|---|---|---|
| P1 | MNBT 4096→2048 单变量 A/B | 除验证接受率回归外，重叠窗口（48%）里 decode 停顿每步减半；代价 prefill −10~15%（TTFT 变长） |
| P2 | RoCEnante 有界 soak | 70min 无异常，但 09-23 崩溃签名正是这条路径 |
| P3 | 3 路并发样本 | 确认 b=3 的 capacity-regime / 缺 12 图是否真拖慢 |
| P4 | 4608 前缀粒度研究 | 最大的 prefill 杠杆，但涉及 KV/mamba dtype 与池容量取舍 |
| — | 同步 workspace recipe + runbook | 记录本次两项变更 |

## 8. 「配方更新后 TTFT 变大」调查（09-26，结论：非配方回退，是负载形态 + 截图口径）

触发：portal 截图对比——09-25 08:43 dsh-MBA 行 TTFT 0.8–1.2s（120k prompt、命中 99.6%、
未命中 ~170–600 tok）vs 09-26 14:07 hermes 行 5.1–7.2s（90–106k、命中 ~91%、未命中 5–11k tok）。
方法：nasubuntu SpendLogs `completionStartTime−startTime` 逐请求重建 TTFT；老配方 boot
（09-23 16:00–09-25 07:00 UTC，2,144 req）vs B3 新配方 boot（09-25 12:30–，207 req）。

- **同桶（未命中量）对比新配方不慢反快**：4–6k：8.4s(n69)→3.9s(n35)；6–9k：6.1s(n167)→5.3s(n97)；
  9–14k：7.7s(n67)→6.9s(n60)；14–30k：18.0s(n24)→12.8s(n10)（老数字含排队，见下）。
  本 boot EngineStats hermes 窗口 Waiting=0、Running=1。
- **prefill 每 token 成本持平**：老配方冷启动 106,835 tok/54.4s ≈ 1.97k tok/s；新配方 hermes
  回归 TTFT ≈ 1.2–1.5s 固定 + 未命中/1,750（边际 ~1.75k tok/s，差在噪声内）。RoCEnante 仅路由
  ≤2MB all-reduce（boot 行），prefill 2048-chunk 的 ~25MB 集合通信仍走 NCCL 回落——prefill
  通信路径与老配方一致；MNBT 2048 的纸面 prefill 惩罚（−10~15%）在生产混合负载下未兑现。
- **hermes 每轮 5–11k 未命中的构成**：cached 边界按 **4,608 的整数倍**推进（73,728→78,336→
  82,944→87,552→92,160→96,768，即 §7 的前缀块粒度税，最多一整块）+ ~5k 每轮真实新内容
  （hermes 子任务各自的后缀）。sawtooth：unc 从 ~5.1k 爬到 ~10.9k，边界推进一块后回落。
- **反向发现：老配方 TTFT 长尾更凶**。老时段未命中 <1k 的 1,024 个请求 p50=1.43s（截图里的
  「快」）、**p90=118.7s、p99=179.5s、max=444s**——max_num_seqs=4 + 慢并发 decode 的排队/
  等待长尾。「之前快」是安静窗口的中位数观感；本 boot 流量轻（210 req/18h）尚未触发排队。
- 数据口径坑：SpendLogs 里 `portal_cached_tokens=0` 的 4 个大 prompt 行（34k–153k，TTFT 4–11s）
  是网关未记录缓存数，非真冷 prefill，勿当 30k+ 桶证据。
- 判定：**无需回滚任何配方变更**。要降 agent 轮 TTFT 的真实杠杆仍是 §7-P4（4608 粒度，
  平均每轮多付 ~1/3 未命中 ≈ 1.5s）与客户端上下文组织；dsh 类对话流量（99%+ 命中）回来后
  TTFT 仍为 ~1s 级。

## 9. exact-M capacity-regime 机制确认 + 验证 profile 就绪（09-26，等窗口，未执行）

- 根因定位（容器内 `vllm/model_executor/kernels/linear/b12x_blockscaled.py::ensure_plan`）：
  plan 在首个 workload 声明 exact-M 集合后**永不替换**；启动 warmup 只按均匀 k 声明
  M∈{6,12,18,24}，adaptive-k/per-batch-k 运行期产生的 M=3,5,9,10,20 全部回落到慢的
  capacity regime（B3 boot 658 条 warning）。envs.py 的 B12X 系列旋钮无一可预声明。
  这解释 §7 的 b=3 实测 147ms vs 带宽模型 122ms、cc3 聚合 78 < c2 91。
- 验证 profile `gb10:~/project/LLM/profiles/20260926T1455-exactm-regimes`（已 commit
  f2d9ff2 + f63c167；workspace 镜像 `execution/llm-profiles/exactm-regimes/`）：
  - 单变量：bind-mount 补丁版 b12x_blockscaled.py，声明 exact-M 时并入 range(2,25)
    （= max_num_seqs 4 × (k_max 5 + 1)）；recipe 与生产 B3 逐字节相同。
  - 载体：launch-cluster.sh local patch 5（.env `B12X_EXACTM_PATCH_FILE(_WORKER)` 触发
    单文件 :ro bind mount；worker 路径替换照 HF_CACHE_DIR_WORKER 模式）。
  - 门禁（run-gates.sh）：G1 容器内补丁标记；G3 capacity warning=0（基线 658）；
    G4 cc3 聚合 ≥88（基线 78，c2 参照 91）；G2 count-200 accept/step ≥3.0（坏 boot 冒烟线）。
  - 回滚：deactivate.sh 一键去 wiring 并重激活 B3。
  - 风险：plan_regimes 多声明 23 档可能推高 workspace（上限 env 2GB）或拖长 boot——
    boot 失败/卡 warmup 即回滚。
- 该 patch 同时是给上游 eugr 的报告素材（通用修法：预声明 2..b_max×(k_max+1)）。
- 上游 spark-vllm-docker 新增 8 提交（capacity checker / memory-profile 三件套 / heap-trim /
  SWA block patch）均不解此项；SWA patch 针对 Qwen3.8+DFlash2 的 SWA 页对齐，与我们无关。
- **执行需用户确认窗口后才开始**。

### 执行结果（2026-09-27 00:30–00:50 +0800，已回退）

- Boot 顺利（~3.5min，无 workspace/plan 报错，RoCEnante live）；G1 挂载 PASS。
- **G3 PASS：warning 658→0** —— exact-M 预声明机制修复成立。
- **G4 FAIL：cc3 median 74.4（77.7/74.4/74.4）**，同日回退后 B3 对照 75.3/77.7 —— 统计无差别；
  b=3 步时 156ms（基线 147）未降。**结论：b=3 的 25ms 差距主因不是 capacity regime。**
- 两个方法论修正：① KV 池 1,061,538→1,037,593（−2.3%）在 exactm 与回退 B3 两 boot 同现
  ——当日 boot 环境噪声（~0.2G），非 patch 代价；② 当日 cc2 短跑方差 47–78（跨两 boot，
  adaptive-k window 32 收敛动态主导 15s 短 bench），跨 boot 聚合对比需长窗口。
- 658 条 warning 在新 boot 数分钟内即出现——主要产生于 boot warmup/capture 阶段。
- 处置：deactivate.sh 一键回退 B3（env/launcher/双机 patch 文件全清，health 200）。
  b=3 慢的剩余嫌疑：缺 12 张 cudagraph、带宽模型系数低估。patch 材料留作上游报告
  （机制修法有效但非该瓶颈成因）。台账见 11-gb10-config-ab-ledger 2026-09-27 行。

## 10. 生产并发 TPS 口径核对（2026-09-27，portal DB 逐秒重建；回应"c3/c4 总 tps 不超 60"）

方法：nasubuntu SpendLogs 逐请求 `[startTime, completionStartTime, endTime]` + completion_tokens，
按秒重建并发窗口，聚合 TPS = 活跃请求的 `ct/decode时长` 之和（时间平均口径）。

- 2026-09-26（本地）全天：b=1 13,367s p50 **27.9**；b=2 1,384s p50 30.0；b=3 **296s p50 40.3
  （p90 44.0）**；b≥4 段 **0 秒**。→ "c3 不超 60" 属实且上界就是 ~44。
- 用户记忆的 c4 = 2026-09-27 09:00 +0800（DB 01:00:42Z）一段 13s/5 请求突发，客户端口径
  **61.8 tps**：新会话冷缓存（13.8k/24.4k 命中、1 路 0 命中），前 3 路 TTFT 8.3–16.7s
  （11k 级未命中 prefill 串行），重叠期长流仅 7.9–8.8 tok/s。
- 归因（全部有数据）：
  1. **c3 的 289 秒 100% 纯 decode（0 秒有并发 prefill）** → 排除 prefill 交叠。
  2. **上下文深度影响弱**：单流 p50 按深度分桶 20k→31.5、50–80k→31.1、110k+→26.9（−15%）。
  3. **内容 acceptance 是主差**：生产 thinking/agent 流量 tok/step ≈2.7（§7），bench temp-0
     counting ≈4.5 → 同步时下 tps 减半（生产 b=1 ≈28–31 vs bench c1 57–59，比例 0.53）。
  4. **并发缩放两条线一致**：per-stream b=3/b=1 ≈0.43×（生产 13.4/31；bench 25/59）——
     带宽受限 sub-linear，无额外异常。
- 结论：生产 c3≈40 / c4≈50–62 是「thinking 内容 acceptance × 带宽并发缩放」的水位，
  非新回归；B3 的 +13.8% 是同口径相对增益。抬生产聚合的现实杠杆仍是 §7-P4（4608
  粒度，间接提高纯 decode 占比与 TTFT）与客户端上下文组织；decode 本身已贴 roofline。

## 11. NVFP4 剩余可测项与事实核验（2026-09-27）

- **4608 是结构性的，非配置**：新旧 boot 日志同一对行 `Setting attention block size to
  4608 tokens to ensure that attention page size is >= mamba page size` + `Padding mamba
  page size by 2.86% ... exactly equal` —— 由 hybrid 模型 mamba 状态页几何决定，recipe 无旋钮。
- **capture sizes 对比（v5 老 boot vs 当前 B3）**：老 `[1,2,4,6,8,`**`12`**`,16,24,32,40,48]` vs
  当前 `[1,2,4,6,8,16,24,32,40,48]` —— §7 的"少了 12"确认为**尺寸值 12 缺失**（非 12 张图）；
  且 adaptive-k 的 M=3,5,9,10,20 同样不在表内 → 这些步用更大的图回放（padding）或 piecewise。
  **这是 exactm 关闭 capacity-regime 假说后，b=3 剩余嫌疑的可用测试项**：
  单变量 boot 扩展 `cudagraph_capture_sizes`（加 3,5,9,10,12,20），门禁看 b=3 步时/cc3。
- NVFP4 剩余测试项排序：① capture-sizes 扩展（上）；② P4 4608 研究（纸面→上游）；
  ③ 上游同步 8 commits（integrity/earlyoom/heap-trim，稳健性）；④ 低价值可选：MNBT 3072
  中点、max_num_scheduled_tokens 微调（2048+draft slots）。
- EXL3 +2G 复测状态：9/25 保留窗口已在 121.6G 机上跑（util 0.885、500k、实测池
  631k=1.26×，桌面估算 ~1.0M 偏乐观——workspace 随 ctx 变化）；**未测的 +2G 角度**：
  util>0.885（0.89 编译 OOM 教训是 119G 时代，+2G 可能解锁）与 InstantTensor 加载器
  （当时 buffer 1.27G > 预算 874M，+2G 可能装下，只影响 boot 速度）——仅在要强化
  EXL3 结构化生态位时才值得开窗。

### §11 两条的窗口结局（2026-09-27 15:15–16:30）

- **capture-sizes 扩展：采纳为生产**。cc3 74–78→94.6/94.6/103.3（+22~27%），长跑 115.5，
  cc3/cc2 0.83→1.27，b=3 反转消除；捕获代价 +5s。b=3 步时之谜关闭（成因 = capture sizes，
  与 exactm 窗口排除的 capacity-regime 构成完整因果链）。CLI 必须裸空格整数。
- **EXL3 +2G 角度已测**（exl3-kv-unlock 两腿）：util 0.90 hard-fail（启动空闲 108.16G <
  需 109.47G → **util 硬上限 ≈0.889**，+2G 解锁不了 util）；pin 15.5G → 池 **1.40×** 零吞吐
  代价（已并入 EXL3 生态位默认）；MNBT 2048 → 池 **2.20×** 但 cc4 −58%/prose −29%
  （该 kit 的池-吞吐权衡由 MNBT workspace 主导，≈9.6G）。见台账 2026-09-27 两行。
