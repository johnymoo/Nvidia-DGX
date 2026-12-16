# mmastrac/glm-5.3-flash-4x-gx10 配方研究与现网差异评估

日期：2026-09-29。克隆：`planning/01-raw/glm-5.3-flash-4x-gx10`（shallow，HEAD
2288993，2026-09-27 前后）。上游：4×ASUS GX10（同为 GB10，128G UMA）TP=4 或
TP=2，vLLM **nightly ddd6fbca** + anchored patches + FlashKDA 17a037d 重编译，
[mentat](https://github.com/mmastrac/mentat) 替代 Ray 做编排。**TP=2 是官方支持
路径**（entrypoint 按 TP 缩放全部默认值），与我们双机拓扑直接可比。

## 一、与我们现网（B12X NVFP4 capturesizes）的参数对照

| 维度 | 我们（B12X 生产，2026-09-27 起） | mmastrac TP=2 | 差异含义 |
|---|---|---|---|
| 基座 | eugr/spark-vllm-b12x（digest pin，B12X 内核/linear） | vLLM nightly + 15 个 anchored patch | 他们的实验层全部只匹配该 nightly |
| checkpoint | local-inference-lab/GLM-5.3-Flash-NVFP4-**Spark** a608241（46 分片 175G，`modelopt_mixed`） | **nvidia/GLM-5.3-Flash-NVFP4**（181.3G）+ DFlash2 drafter 2.2G | 同族不同重打包；他们实测 LibertAIDAI 量子化版有词内损坏，nvidia 版干净（我们未见同类损坏） |
| 编排 | Ray（B12X launch-cluster.sh） | mentatd（选主/健康门控路由 :6381/状态页 :8082） | 运维面不同，非性能项 |
| RoCE | 单根口钉死 `B12X_ROCE_HCA=rocep1s0f0`（09-25 采纳，消除崩溃签名） | **双 PCIe 根口**（第二根口独立子网，MTU 9000），NCCL_IB_HCA 双卡 | 双根 all-reduce 110→190 Gb/s，prefill +11%（不是 40%），decode 不动 |
| KV | pin 8G = 1.04M tok（fp8），max_model_len **500k** | pin 8G = 1.10M tok（fp8_e4m3），max_model_len **160k** | 池同量级；他们 TP=2 放弃长上下文 |
| MNBT | **2048**（09-25 P1：decode 4.5→10.6，prefill −10~15%） | 8192 + `LONG_PREFILL_TOKEN_THRESHOLD=2304`（公平帽） | 机制等价：我们的 MNBT 已把长 prefill 每步份额压到 2048≈他们的 2304，无增量 |
| max_num_seqs | 4 | 无 RecoverSSM 时同为 **4**；RecoverSSM 后 16 | KDA 状态数是共同瓶颈；他们的 RecoverSSM 逐请求 1 状态（bit-exact）是并发解锁器 |
| 投机解码 | 自带 MTP 头 k=5 + adaptive-k（window 32 + per-batch 表） | **DFlash2 独立 drafter k=7** + 学习式 adaptive-k（2/3/4/5/7 档） | 他们 decode 优势的主要来源；MTP 回退口径 57.2/54.4/45.6 ≈ 我们现状 |
| 自定义 kernel | 无（B12X 自带） | megamoe NVFP4 decode/prefill MoE、Triton sparse MLA（3.3×）、dense 层 FP8/W4（+14-20% decode）、SP prefill（+17%）、arx RDMA all-reduce（13-27µs vs NCCL 80-90µs） | 全部是 nightly 文件替换，B12X 不可移植 |
| thinking-off | 模板默认 + `--reasoning-parser glm45`；**实测痕迹落在 content**（2026-09-29 探针） | 模板映射 enable_thinking:false → `Reasoning Effort: Low` + always-parse patch；count 6/6 干净 | 见 §三-3，可低成本对齐 |
| spin-wait | shm_broadcast `busy_loop_s` 默认 **1s**（grep 证实） | patch 到 **0.002s**（GB10 CPU/GPU 共享功耗预算：decode↑、SoC −20°C） | 可移植，见 §三-1 |
| boot | ~2.5 min（权重热缓存） | ~3.5 min（处理权重快照，冷 ~8 min） | 相当 |
| 质量守护 | menu47/GSM8K 台账 | smoketest 8 用例（可判答案）+ preflight/fabric-check 自检 + GSM8K 97.2%/HumanEval 156/164 持平 | 自检思路值得抄（fabric check: NCCL Ring 应 > Tree，倒挂=DAC 慢态锁存，断电才清） |

## 二、性能对照（TP=2，注意口径差）

他们 README 顶部数字 = **全实验层开启**；我们 = portal 路径生产实测。

| 口径 | 我们 capturesizes | 他们 TP=2 全栈 | 他们 stock TP=2（估算） |
|---|---|---|---|
| decode structured c1 | 59.0 | 89.5（RigMark low） | ≈64（按 TP=4 stock/full 比例折算） |
| decode prose c1 | 34.3 | 36.4 | ≈26 |
| prefill 32k 冷 | 1,421–1,818 | 2,929 | ≈1,616 |
| prefill 128k 冷 | 1,792 | 2,864 | ≈2,000± |
| 并发聚合 | c1→c4 struct：57→76→100→119；c4 think 119–127 | code 1/2/4/8 流：74/84/117/130（16 流上限） | — |
| 投机接受率 | 83%（MTP k5+adaptive） | DFlash2 structured 97%/code 75%/prose 24% | — |

**读法**：他们全栈相对自己的 stock +40–70% decode / +80% prefill；而 stock
TP=2 ≈ 我们现网水平。**优势主体是实验层（DFlash2 + 自定义 kernel），不是基座
调参**。其中最大的单项是 DFlash2（structured 接受率 97% vs 我们 MTP 83%）。

## 三、可行性评估

### 路线 A：整栈迁移到 mmastrac 镜像（TP=2 官方支持）

> **2026-09-29 修订：用户确认自用、无 license 要求 → DFlash2（CC BY-NC-ND）
> 阻塞解除，路线 A 升级为可行首选。**

- **收益**（上游 TP=2 实测，全实验层）：structured decode 89.5 vs 我们 59
  （+52%）、prefill 32k 冷 2,929 vs ~1,700（+70%）、128k 2,864 vs 1,792（+60%）；
  RecoverSSM 并发上限 4→16（8 流 decode +44%）；工具调用贪心分歧 10/40→0/40；
  快照重启 3.5 min。adaptive-k 已按 TP=2 拟合（32.1,1.32,0.427），无需移植我们的表。
- **磁盘**（2026-09-29 实查）：gb10 余 1.3T / gb10-2 余 671G，各需 181G
  （nvidia 权重）+ 2.2G（DFlash2 drafter）—— 两台都放得下。
- **权重策略**：下 **nvidia/GLM-5.3-Flash-NVFP4**（181.3G，他们的实测路径），
  不复用 local-inference-lab Spark 重打包（46 分片 175G，分片布局/config 怪癖
  未知，他们的补丁锚定 nvidia 版行为；省 6G 不值翻车风险）。
- **剩余风险**（窗口内需门禁覆盖）：
  1. **上下文回归**：他们 TP=2 默认 MML **160k** vs 我们 500k。可
     `MAX_MODEL_LEN=500000` 覆盖，但上游按 160k 拟合，未验证 —— 需 500k 长
     prompt + KV 池线门禁（我们现网 1.04M 池跑 500k 无压力，他们 1.10M 同量级，
     预期能过）。
  2. **vision 未 benchmark**：模型原生多模态（vision tower BF16 保留），
     他们只设 LIMIT_MM image:16、无视觉数字 —— 需视觉 6 题门禁（B12X 曾 6/6）。
  3. **新 checkpoint = 新精度基线**：nvidia 重建 ≠ Spark 重打包，需 menu47
     重跑对带（我们历史带 32/38 off、37-38/47 think）。
  4. **portal 对接**：vLLM :8002 直连（LiteLLM 把 gb10:8890→gb10:8002 即可，
     别名 deepseek-v4-flash-0731 在 portal 层不动）；或走 mentatd-serve :6381
     （健康门控，但多一层新组件）。首版建议 :8002 直连。
  5. mentat/排障是全新运维面；保留 B12X 全套作为回退路径。
- **计划**（沿用老规矩：准备不动生产，开窗需确认）：
  - **Phase 0（无服务影响，可先行）**：两台 aria2c 经代理多连接下 181G+2.2G
    （单连 0.2–2.6 MB/s，16 连按 5–15 MB/s 估 4–10h/台，过夜任务）；gb10
    `image/build.sh`（aarch64 本机构建，FlashKDA 编译 ~98s）；mentat 0.14.0
    （有官方 arm64 镜像）；镜像 docker save/load 到 gb10-2；compose/.env
    TP=2 + HEAD_HOST。
  - **Phase 1（验证窗口，生产停 ~1–1.5h）**：停 B12X → 起 mmastrac 栈 →
    门禁：smoketest 8/8、decode struct/prose c1、cc2–cc4 struct/prose/think、
    prefill 阶梯 8k–128k、视觉 6 题、count-200 确定性、menu47 对带、MML 500k
    覆盖测试 + KV 池线、fabric-check 行。保留判据（建议）：decode struct c1
    ≥70（+20% 起）、prefill 32k ≥2k、cc4 ≥119（不回退）、视觉 6/6、menu47
    入带。不达标 → 停栈 + `bash ~/glm53-nvfp4-eval/start-nvfp4.sh`（2.5 min
    回生产）。

### 路线 B：可移植项进入现网 B12X（按价值/风险排序）

1. **busy_loop_s 1→0.002**（spin-wait patch，nacyot/mmastrac 双源验证）。
   B12X `shm_broadcast.py:135` 默认 1s 自旋；GB10 CPU/GPU 共享功耗预算下
   0.002 实测 decode↑ + SoC −20°C。**零上游依赖**：patched 文件 compose
   bind-mount（我们已有 HF_CACHE_DIR_WORKER 挂载先例）或镜像层 sed+提交
   profile。风险低、可单独回退。**建议开窗验证**（decode c1/cc4 + 温度）。
2. **thinking-off 语义对齐**：已证实我们痕迹落 content（production 探针
   2026-09-29，reasoning 空、content 带 "The user is asking…" 前导）。
   他们数据：empty-think 长输出损坏 3-8/8（多 checkpoint 通用），映射
   Reasoning: Low 后 6/6 干净。我们 count-200 全对 → 程度较轻，但 content
   污染本身是 portal 可见的输出质量问题。候选做法：自定义 chat template
   （`--chat-template`，recipe 级零补丁）映射 thinking:false→low + 验证
   glm45 parser 是否始终跟踪 `<think>`；若 parser 不跟则需文件 patch（同 1
   的挂载机制）。**建议与 1 同窗验证**（menu47 或 count 系 + 前导检查）。
3. **双 RoCE 根口**：+11% prefill、decode 不动；需第二根口子网编址 + 我们
   09-25 刚钉死单口消崩溃路径，稳定性风险不对称。**暂缓**（prefill 不是当前
   痛点）。
4. **long_prefill_token_threshold**：B12X 原生支持（`config/scheduler.py:78`），
   但我们 MNBT 2048 已是等价公平机制。**无增量，不做**。
5. **不可移植**（nightly 文件替换类）：DFlash2、RecoverSSM、megamoe/Triton
   MLA/dense-FP8/SP/arx、权重快照。若未来迁 nightly 基座再议。

### 运维思路可白嫖（无窗口需求）

- **fabric check**（NCCL Ring 应显著 > Tree，倒挂 = CX7 DAC 慢态锁存，reboot
  不清、须断电 1 分钟）——可加进我们 status/start 脚本作链路健康判据。
- **GID index 每次启动推导、永不 pin**（GID 表按 (地址, RoCE 版) 出现顺序
  索引，跨 reboot 会移位）——与我们的 B12X_ROCE_HCA 钉口互补，值得核对
  B12X 的 GID 处理方式。
- **smoketest 8 用例可判答案**（首个用例可甄别非 GLM-5.3 权重/加载错位型
  "流利胡话"）——比我们 1+1=2 冒烟强，可移植为脚本。

## 四、结论

该配方是我们现网的"同硬件激进版"：优势在实验层（DFlash2 + 自研 kernel），
基座调参与我们已收敛到同一水平。**2026-09-29 用户确认自用无 license 要求后，
DFlash2 阻塞解除，路线 A（整栈迁移）成为首选候选**：预期 structured decode
+52%、prefill +60~70%、并发上限 4→16。执行按两阶段：Phase 0 权重下载/镜像
构建/mentat 部署（不动生产，过夜即可跑完），Phase 1 验证窗口（停 B12X ~1–1.5h，
门禁含 MML 500k 覆盖、视觉 6 题、menu47 对带三个我们特有的风险点；不达标
2.5 min 回退）。路线 B 的 busy_loop_s / thinking-off 模板两项在迁移决策前
暂缓——若迁移成立，它们随新栈自带（busy_loop 已默认 0.002，模板已对齐）。
