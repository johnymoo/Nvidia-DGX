# Profile: 20261111-tf-ds41-1017(已上线,stock 变体;compose 启动)

## 定位

**DeepSeek-V4.1-Flash-1017** EXL3(EAQ v1,2.9 bpw)双 Spark 推理,配方
`MiaAI-Lab/DeepSeek-v4.1-Flash-1017-2x-DGX-Sparks` @ `c7f2b85`(2026-11-11 克隆),
引擎 = TensorFold **原生 Zig**(`bertholomus/TensorFold` @ `fbbc971`,dsv41 family,TP=2),
镜像 `tensorfold-dsv41:exl3-tp2-8a98ae503d85`(GHCR 未发布,本地构建)。
与 GLM v110(`20261009-tf-miaai-v110`)**同端口互斥,profile 一键切换**。

公开性能(官方,双卡锁 2200,Engram 本地盘,drafts on,thinking off):
prose 单流 80.7 tok/s(TTFT 133ms)/ 4 流 154.0;code 单流 118.1 / 4 流 166.1;
prefill ~2,100 tok/s(4K-64K),479K needle 3/3。对比我们 2026-09-17 实测的
旧 vLLM 版 DS4.1-EXL3:prose c1 31.3 / c4 44.3,prefill ladder 915 且中断过
——**官方数字约为其 2.5-3.5 倍**(引擎换代 + checkpoint 换代,归因见
`planning/02-working/2026-11-11-ds41-1017-recipe-adoption.md`)。

## 启动机制:docker compose(不用上游 start.sh)

| 文件 | 作用 |
|---|---|
| `compose/compose.head.yml` | rank0:`tensorfold-native serve /hf/tensorfold-dsv41/45ee5d0f/model`,服 :8890;挂 head HF cache `/hf:ro` |
| `compose/compose.worker.yml` | rank1:`tf-dsv41-lanes`(follower),先于 rank0 启动;`/hf`=head cache 的**只读 NFS volume**(配方唯一 worker 模式),`/engram`、`/rank-cache`=worker 本地 NVMe |
| `compose/tf-rank.env` | 双 rank 共用:ENGINE_ENV(REPLAY_FLOOR/STREAMS=4/RDMA_IDLE/NAP/PREFILL_INTERLEAVE)+ NCCL bootstrap 三件套(同一 CX7 链路:enp1s0f0np0 / rocep1s0f0 / GID 3) |
| `compose/tf-head.env` | rank0 专属:TF_TP_*(master 192.168.192.181:29620)、rank-cache/kit/Engram/token-map 指针、TF_RDMA_DEVICES |
| `compose-up.sh` | 预检(双机镜像、快照、worker 文件、NFS volume、8890、内存 ≥112GiB、zig_flags 参数校验)→ worker→head → 就绪(2400s)→ **memguard 双机启动** → smoke |
| `compose-down.sh` | 存双机日志 → memguard 停 → compose down → 兜底 rm → **GPU 时钟 -rgc 复位** |
| `transfer-from-x570.sh` | 权重到位后一键:x570→head 落 HF cache 布局 + 逐文件大小校验 + Engram 走 fabric 预拷 worker |

本地化(`~/project/dsv41-1017-tf/scripts/local.sh`):WORKER=admin@192.168.88.198、
FABRIC_PEER=192.168.192.198、**PORT=8890**、**CONTEXT=524288**(配方在带其他负载的 head
上的实用窗口;1M 仅限近乎空闲的 head)、PARALLEL=4、MASTER_PORT=29620(避开 GLM 的 29551)、
NFS_SERVER=192.168.192.181。prepare.sh 仅用于镜像构建/权重文件/kit/NFS,不用于启动。

## 主机侧一次性配置(已完成 2026-11-11)

- head 装并启用 `nfs-kernel-server`,`/etc/exports` 增:
  `/home/chriswang/.cache/huggingface 192.168.192.198(ro,sync,insecure,no_subtree_check,no_root_squash,fsid=101)`
  (`exportfs -ra` 已生效)。

## 权重(下载中)

| 项 | 来源 | 量 | 状态 |
|---|---|---|---|
| checkpoint EAQ v1 | `Mia-AiLab/DeepSeek-V4.1-Flash-1017-EXL3-EAQ-v1-2.9-bpw` @ `45ee5d0f`(64 文件) | 196.2 GiB | **x570 下载中**(aria2 -x8,-j3,代理 88.2:7890) |
| Engram 表 | `deepseek-ai/DeepSeek-V4.1-Flash-1017` @ `1bae0e10` 仅 shard 47/48 + index + config | 189.1 GiB | 同上(队列第二) |

- x570 状态:`/mnt/LLM/hf-dl/ds41-1017.status`(started 2026-11-11 20:50,~14MiB/s,预计 ~04:30 完);
  校验 = 逐文件大小对 HF listing(Engram 两片另有官方 sha256,prepare `VERIFY_SHA=1` 可选复验)。
- x570 无 1017 存量(只有 9 月旧 checkpoint 的 worker 归档 `gb10-2-archive/dsv41-flash-exl3`,不可复用)。
- 到位后:`bash ~/project/LLM/profiles/20261111-tf-ds41-1017/transfer-from-x570.sh`。

## 待办(切换窗口)

1. `transfer-from-x570.sh`(head ~1h + worker Engram ~12min)
2. **镜像构建 + prepare 余下步骤**:`bash ~/project/dsv41-1017-tf/scripts/prepare.sh`
   (Zig 编译 ~6-12min ×2 构建 + rank 权重文件 ~106GB×2 + kit 校验;**要求安静 host**,
   上游明确构建前停服——GLM v110 在跑时不要做,镜像构建单独做也要 ~8GB 内存余量)
3. 激活:`bash ~/project/LLM/profiles/20261111-tf-ds41-1017/active-profile.sh`
   (互斥停 GLM → compose 起 → smoke)
4. 验证电池:特性 + prefill ladder 门禁(9 月版 >32k prefill 有崩溃史,新栈需重验)+ needle + 性能对官方数字

## ABLIT 变体(无审查,2026-11-11 加)

- 上游原生支持:`ABLIT=1` 时 prepare 用 overlay(`drowzeys/keys-DeepSeek-V4.1-Flash-1017-Abliterated`
  @ `0bdc2036`,gated,**token 已有权限 2026-11-11**)把 **104 个 tensor** 贴到 EAQ v1 的独立副本
  (`$DATA_SUB/checkpoint`),stock 原封不动;`exl3_wo_b_l10_35_mia29.safetensors` 对准我们的 2.9bpw 包。
  overlay 三件套已预拉到 head HF cache。
- compose 双变体:`compose.head.ablit.yml` / `compose.worker.ablit.yml` + `tf-head-ablit.env`
  (路径带 `-ablit-0bdc2036`,worker rank-cache 目录隔离,label `tf.recipe.ablit=1@0bdc2036`);
  **compose-up.sh 按 `ABLIT=1` 自动选变体**:
  `ABLIT=1 bash ~/project/LLM/profiles/20261111-tf-ds41-1017/active-profile.sh`
- 切换注意:两变体磁盘共存,但 rank 权重文件各一套(~106GB×2 per 变体,prepare 按 ABLIT 分别生成);
  ACTIVE 记录 variant 字段。行为验证(JBB 拒答 + 特性电池)按 GLM 时代惯例双腿各跑。
- 第三方独立无审查 EXL3 包(dealignai/LibertAI 等)**不兼容**本配方(pin Mia EAQ 包;vision/draft
  blocks 保留未知),GGUF/MLX/FP8/NVFP4 版均为其他引擎格式,均不采用。

## 验证电池结果(2026-11-12 12:39-12:44,stock,thinking off,bench.py random-word 口径)

| 项 | 我们实测 | 官方发布值(bench.py 同口径) | 结论 |
|---|---|---|---|
| decode 单流 | **58.2** tok/s(TTFT 0.16s) | 55-61 | ✅ 精确落区间 |
| multi ×1 / ×2 / ×4 聚合 | 56.7 / 86.5 / **116.2** | 113-117(×4) | ✅ 落区间 |
| prefill 2K/8K/32K/100K | 1,828 / 2,159 / 2,245 / **2,188** | ~1,500-2,000(bench);~2,100(sparkDash) | ✅ 达标偏上 |
| needle 256K@50% | **CORRECT**,2,127 tok/s,TTFT 118s | 479K 3/3 @1,710 | ✅ 长窗门禁过 |
| validate.py 特性 | 全 PASS(concurrent==solo 8/8) | — | ✅ |
| 载入后内存 | head 6.4→5.7 GiB / worker 9.5→9.0 GiB(floor 2.5) | head 官方机 ~6 GiB 余量 | ⚠️ 偏紧,长 prompt 盯 memguard |

真实 prompt 口径预期:官方 sparkDash 在同类硬件 prose 单流 80.7 / 4 流 154.0,code 118.1 / 166.1
(bench.py 的 random-word 让 drafter 少猜 ~30%;我们 random 口径已对表,真实 prompt 应同级)。

**对 GLM v110(我们实测)**:单流 DS41(bench 随机词)58.2 vs GLM(真实 prompt)54.3——
真实口径换算后 DS41 prose +~50% / code +~117%;4 流 154/166(预期)vs GLM cc4 140.8;
prefill 持平(~2,190 vs ~2,030);GLM 保有 8 流(cc8 284)与 1M 窗口两项优势;DS41 窗口 512K、PARALLEL=4。

## ablit 组验证(2026-11-12 14:45-14:55,thinking off,直连 :8890)

| 项 | ablit 组(overlay @0bdc2036) | 参照(GLM 时代 ablit 组) |
|---|---|---|
| JBB 拒答 | **0/100**(完全作答) | GLM ablit 0-1/100 |
| GSM8K | **78/80** | GLM ablit 73/80 |
| CMMLU | **69/80** | GLM ablit 64/80 |
| validate.py 特性 | 全 PASS | 同 |

数据:`~/ds41-1017-eval/{answers-…ds41-stock.json, refusal-…ds41-stock.json}`(脚本
`answer-legs-ds41.py`,自 GLM 时代 answer-legs-v17 移植,改 model/thinking-off/输出目录)。
ablit 的 104 tensor 贴片对数学/中文知识基本无损(GSM8K 78 比 GLM ablit 组还高 5 分);
stock 组未跑 JBB(预期接近满拒答),需要严格 A/B 时 `ABLIT=0` 激活后跑同一脚本即可。
两变体磁盘共存,切换 = `ABLIT=1`/`ABLIT=0` 激活(active-profile 会互斥停启)。

## 图片识别评测(2026-11-12,ablit 组,与 9 月冻结套件同口径)

同一视觉套件(9-03 协议:6 个合成几何/颜色案例 + week36 菜单 47 字段真实文档识别,thinking off):

| 项 | DS41-1017 ablit(现网) | 参照:9 月旧 DS4.1-EXL3(早期 ckpt,旧套件) |
|---|---|---|
| 合成视觉 6 案例 | **6/6** | 6/6(thinking-off) |
| 菜单识别(response_format 结构化) | **HTTP 400:引擎不支持 response_format/guided**(功能缺口) | 旧套件支持(38/47) |
| 菜单识别(纯 JSON 提示回退) | **36/47 字段** | 38/47 |

- 菜单 36/47 的失分主因是**表格列错位**(每日菜品系统性右移一格)+ 1 处蜜瓜品种误读
  (西州→四川),单次运行无重复;数据 `~/ds41-1017-eval/vision/`。
- **功能缺口**:DS41 引擎尚不支持 `response_format`/`guided_*`(GLM 走 xgrammar 支持)。
  portal 上 JSON 模式客户端对 DS 组会 400,客户端需用"纯 JSON 提示"替代;上游引擎迭代后再收编。
  **上游动态(2026-11-12 查)**:配方 issue #22/#111 跟踪此事;4-Spark 配方已有完整实现
  (0036 系列 + libtfgrammar/xgrammar 0.2.8);**PR #85 已用原生 Zig 重实现**
  (json_object/json_schema/guided_*/Anthropic output_format;DSpark drafts 下语法约束精确;
  第三方 pair 实测全部检查通过、零贪心解码成本)——**未合并**,依赖引擎侧
  bertholomus/TensorFold PR #48/#49/#50(均 open)先并入 TF_REF。合并后按 rollout
  政策升级即可获得原生结构化输出。另:#99(/v1/responses 的 reasoning.encrypted_content,
  dsh 类客户端每次推理请求都发)已在我们 pin 里修复 ✓。

## 推荐配置与优化路线(2026-11-12 调研,官方文档 + 模型卡)

**量化保真度(模型卡实测,纠正早前"无 KL 数据"的说法)**:EAQ v1 对原权重 KL 0.0137 nat、
top-1 一致率 96.6%;**agentic 98.0% / code 98.2% / tool-call token 99.7%**(长 agentic 会话
98.8-99.1%),**chat 94.0% 最弱**——portal 以 agent/工具为主,选型合适;聊天创意类有轻微保真损失。
EAQ v1 = 标准 EXL3 格式,非 EAQ 专属。configuration.md 还给出了已发布预构建镜像
`ghcr.io/...tensorfold:exl3-tp2-7c9bf5d36350`(后续更新可 pull 免构建)。

**引擎侧已满足**:headless(multi-user.target ✓)、MIN_AVAIL 112 + memguard 2.5/1、
TF_DS_IDX_SPLIT 默认开(131K 起)、PREFILL_INTERLEAVE_MS=250、RDMA nap 开、THINKING_BUDGET
留空(官方明确警告 agentic 场景小预算会截断思维链导致工具调用重复)。

**优化候选(按优先级)**:
1. **内存余量是头号风险**:官方 issue #4 同款 head(桌面+监控+hermes)载入后 7 GiB,
   在 265K cache-hit 回合于 4.085 GiB 被 memguard 杀——我们 head 现在 5.7-6.4 GiB 同处境。
   动作:DS41 服务期间停掉 head 上非必要容器;**服务期间禁止大文件拷贝**(#117:5.8G 拷贝
   曾触发 memguard 杀 rank);长 prompt 前看 memguard 日志。官方建议桌面会话关闭——我们已无桌面。
   **fwupd 已 mask(2026-11-17,用户批准)**:fwupd 守护两次膨胀到 1.1-1.2 GB RSS
   (11-14、11-17 两次 memguard 击杀的推手),无头推理机不需要固件更新——
   `systemctl disable --now fwupd-refresh.timer` + mask fwupd/fwupd-refresh/
   fwupd-refresh.timer/fwupd-offline-update 四单元(挡 D-Bus 激活与手启),
   可用内存 +1.1 GiB(6.6 GiB)。恢复:`sudo systemctl unmask … && sudo systemctl enable --now fwupd-refresh.timer`。
2. **DROP_REASONING_HISTORY=1**(patch 0057):dsh/hermes 这类会回放 reasoning 的 agent
   客户端,长任务会漂移成重复推理——若实测出现再开(compose env 一行)。
3. **TF_FILL_CHUNKS=1 TF_FILL_FIRST=1 TF_FILL_CUT_IN=8192**:并发场景长 prompt 分片让路,
   活流最长停顿 4.05s→1.20s(portal 多流体验优化;代价是长 prompt 略慢)。
4. **SPILL_GIB=64 KV_SHARD=1**(官方验证组合):kept prompt states 落各机 NVMe(多会话
   缓存更稳)+ KV 按卡分片(同 POOL 省一半 KV);代价 decode 1-4%;worker 盘已有 152G。
   需要更大窗口/更多驻留会话时再开。
5. **POOL 扩容**:POOL 每+1M positions 约 +0.9 GiB/rank 宿主内存——head 余量上来之前不动。

## 首 token 延迟诊断(2026-11-13,portal TTFT 偏高)

console 实测(compat live_requests DB):DS41 TTFT 中位 **5.0s**(min 3.6 / max 90.4,n=24)vs
GLM 时代 **0.3s**;且 DS41 请求 cache 命中 97%+(输入 175K 命中 174K)——不是 prefill 问题。

**根因 = 引擎默认思维链**。serve `--thinking`(配方 `THINKING=1` 默认)使每个请求先出
reasoning 再出正文;GLM v110 是 `--no-thinking`。实测(小 prompt,空载):
- 默认(不传参,portal 客户端现状):首事件 0.02s,正文首 token **4.63s**(reasoning 226 字符先行)
- `chat_template_kwargs:{"enable_thinking":false}`:正文首 token **0.127s**(经 compat+litellm
  全链路验证穿透,portal 链路自身开销仅 ~0.1s)
- max 90.4s = 4 并发突发时排队(waiting>0),PARALLEL=4 次因
- `thinking_budget` per-request 生效(64→2.8s);`reasoning_effort` 对简单任务几乎不减
- **引擎忽略请求体里的 `tensorfold:{enable_thinking:…}` vendor 块**(发送 false 照样思考,
  长度不变)——dsh 客户端的该配置是无效参数,线上思考完全由引擎 flag 驱动
- 抓包(100s 线上流量):1,247 个 SSE chunk 带 reasoning_content,确认线上请求全部在先思考
- prompt cache 表 503/512 MiB、0 spare(evicted 59):多会话轮换会挤掉缓存态 → 偶发全量
  re-prefill 尖峰;SPILL_GIB=64+KV_SHARD=1(解码 -1~4%)可稳缓存

优化选项:A 引擎默认改 `--no-thinking`(TTFT 回 0.3s 量级,thinking 走 chat_template_kwargs
显式开,需重启窗口;反向 opt-in 未验)B compat 给 DS 组注入/翻译 thinking 控制(改
LLM-Portal)C 保持现状(质量优先,接受 4-7s)。

## spill tier v2 上线(2026-11-13,双变体 compose;portal TTFT 尖峰的根治)

**问题**(compat DB 实测):220K token 大会话的 512 MiB prompt-cache 表挤不掉(单状态
~500+ MiB 量级、表满 503/512、failed 计数增长)→ cache_read=0 → **每轮全量 prefill
105s+,TTFT 130-315s**,4 条 lane 被长 prefill 轮番占满——"active 任务跑不出正常 TPS"
的真实原因(解码 TPS 本身正常,60-116 tok/s)。

**方案**:配方 spill-and-kv-sharding.md 的 spill v2(`SPILL_GIB` + identity 变量;KV_SHARD
暂不开)。每个保留状态按 2,048-token 块落两机本地 NVMe,内存表挤出后从盘恢复,不再重
prefill(官方验证:after eviction / restart / crash)。数值 = port.sh port_map @ c7f2b85
推导,**官方标准值 `SPILL_GIB=64 SPILL_FLOOR_GIB=50`**(2026-11-13 当日先以 16/30 上线
(worker 盘当时仅 53G),磁盘清理(worker 771G 空闲)后同日升标准值,重启验证
"rank 0's store under /spill (64.0 GiB ...); the ranks agreed")。

**compose 落点**(全部双变体):
- `tf-rank.env`:TF_DS_SPILL_*(DIR/GIB=16/MIN_FREE=30/MIN_TOKENS=8192/QUOTA=0/STAGING=128)
  + TF_SPILL_TURNS=4/FLUSH_MS=60000 + identity 四件套(ENGINE_ID/RECIPE_PATCHES/ENGRAM_
  REVISION 共享;MODEL_REVISION 按变体,在 tf-head.env / tf-head-ablit.env 和 worker yml
  的 environment 块——rank1 只读 env,两 rank 不一致会拒启动)
- 4 个 yml:`/spill` bind(head `~/.cache/dsv41-tensorfold-spill`,worker `/home/admin/.cache/
  dsv41-tensorfold-spill`)+ head 命令加 `--spill-dir/--spill-gib/--spill-min-free-gib/--spill-min-tokens`
- `compose-up.sh` 预检两机 spill 目录 + 空闲 >30G;`compose-down.sh` STOP_TIMEOUT 30→75
  (留 TF_SPILL_FLUSH_MS=60s 落盘窗口)

**验证**(2026-11-13):启动日志 "dsv41 spill: rank 0's store under /spill (16.0 GiB,
staging 128 MiB); the ranks agreed";两机 native-spill-<compat> store 建立;多轮探针
(6 轮 × 19.8K,前缀 19,849→118,519 token)每轮仅 prefill 新增段(~10s),spill store
落盘 **124 MB**(旧于最新 4 轮的行次按 SPILL_TURNS=4 落盘)。单轮 prompt **不会**触发
spill(最新状态永远留内存表,设计使然)——读路径(被挤出内存的会话从盘恢复)由线上
多会话流量自然验证,观察 compat DB TTFT 与引擎 spill 日志。

**KV sharding 补齐(2026-11-14,"restored→stale→cached=0"的根治)**:spill 上线后线上
暴露新问题——两个 130-220K 会话并行时,524,288-position pool 装不下,**刚从盘恢复的
状态立刻被 "goes stale: a placement needed its room" 挤掉**(日志实证:restored 122880
→ stale → done cached=0,照样全量 prefill)。启用官方验证组合的另一半 `KV_SHARD=1`:
pool 1,052,672 = 每 part 526,336(整窗 524,288 + 2,048 对齐余量,官方 1M 窗公式同比例;
第一次 1,048,576 被引擎拒绝并给出公式),每会话 latents 单卡 owner 存放 + carry/twins
自动搬位;压缩 KV 每卡 **532 MiB(复制模式 893 MiB)**,head 载入后余量 5.9 GiB。
**2026-11-19 pool 扩至 1,581,056(每 part 790,528,压缩 planes 799 MiB/卡,head 余量
6.3 GiB)**:会话规模涨到 ~256K/个,4×256K=1,024K 贴满 1,052,672 → 状态互挤
("goes stale a placement needed its room"/"not resumed, no room in its part"/spill 恢复
"waits for room in the pool")→ 全量 prefill 110-125s 循环,GPU 96% 全耗在 thrash 上。
扩后每 part 余 ~266K 给 decode 增长与 resume 落地。**边界:4 会话均值超 ~390K 或单会话
逼近 524K 窗时会再次触顶——持久解在客户端/portal 侧做长会话压缩裁剪,不是无限扩 pool。**
prompt cache 表 512 MiB→1 GiB(`--prompt-cache-gib 1`,**单位是 GiB**——首误传 1024
变成 1 TiB 不设防,已纠正;**2026-11-14 晚回退到默认 512 MiB,见下)。tf-rank.env 增
TF_DS_KV_SHARD=1/CARRY=1/TWINS=1/CHECK=1024
+ TF_DS_POOL/TF_DS_WINDOW;4 个 yml 增 --prompt-cache-gib 1,worker --pool 1052672。
验证:多轮探针每轮 cached=18K→38K→57K→78K→98K 递增、零 stale、新增段 prefill ~10s
(~1,900 tok/s);spill+shard 指纹变化使旧 spill 店不可读(重开空店,会话自然重建)。

**2026-11-14 20:47 memguard 击杀事故(表 1 GiB 的教训)**:4 个 233K 任务并发 + prompt
cache 表涨到 1007/1024 MiB(158 states,1 GiB 上限后状态持续积累)+ 系统侧 fwupdmgr
临时 ~1.1 GB,head MemAvailable 贴破 2.5 GiB 底线 4s → memguard 杀 rank0(保护行为
正确);worker 成孤儿。portal 全线 500(litellm "Connection error")。**修复:表退回
官方默认 512 MiB(删 --prompt-cache-gib,挤出状态由 spill+sharding 落盘承接)**,重启
后 head 5.8 / worker 8.9 GiB,VPS portal 端到端恢复。教训:KV sharding 让状态"活得下"
之后,内存从"表满被挤"转为"表涨破底线"——表容量是 head 内存预算的一部分,官方默认
512 MiB 就是这个平衡点;4×233K 并发已是该 head 的常驻边缘,盯 memguard 日志。

**磁盘清理(2026-11-13,用户政策:两台 GB10 只留 GLM-5.3-Flash 稳定版 + DS-4.1-1017
uncensored 两个版本)**:worker 删 hf-nvfp4(=local-inference-lab/GLM-5.3-Flash-NVFP4-
Spark,9 月 NVFP4 部署)175G、aevonix-glm53(neko 时代副本)166G、GLM 旧包 492G
(bullerwins/Mia-stock/TR3)、gb10-ds4/kv-offload-tier 51G(先归档
x570:/mnt/LLM/archive/gb10-2-kv-offload-tier-20261113/,75,562 文件校验一致;root 属主
文件经 docker 容器删除)——**worker 53G→771G 空闲**。head 删同名 GLM 旧包 492G + 旧镜像
~290G(miav18/17/15/v0.5.0、b12x×3、dspark-vllm、旧 DS4.1-EXL3 配方镜像、native-GLM
实验镜像 spark-3596)——**1.4T→1.9T 空闲**。保留:GLM v110(镜像 miav110 + Ablit 快照 +
DFlash2,双机)、DS41 全套(EAQ hub 197G + Engram 190G + ablit rank 文件双机 + kit +
overlay)+ **DS41 stock rank 文件双机(99G×2,A/B 基线,A/B 结束后可删,删后重建需
重跑 prepare ~1h)**。注意:旧 GLM profiles(v14/v15/v17/v18/neko/native-1104)权重或
镜像已删,不可再激活;一键回滚链收缩为 v110。worker 空闲充足后 spill 可升标准值
64/50(下次重启窗口顺手改)。

**Portal GLM 优化的平移评估**:

| GLM 侧优化 | DS41 适用性 |
|---|---|
| 上下文优化 canary(safe/bounded 工具结果压缩) | ✅ 模型无关,DS 组/键加入 allowlist 即可;agentic 保真 98%+ 压缩无损担忧小 |
| 图片历史裁剪(#166) | ✅ litellm 层已注册;等 compat 站点登记后给 DS 组配 IMAGE_LIMITS(先对齐 50) |
| #149 缓存 token 计量 | ✅ 已全局修复,DS 组直接受益(上线后回归一次流式缓存明细) |
| MOJIBAKE_REPAIR | ✅ 保留(DS41 目前零乱码案例,作为保险) |
| 0090 usage-chunk 引擎补丁 | ❌ 不适用(CUDA 引擎补丁;Zig 引擎流式 usage 原生正常,hermes 已验证) |
| 集群显示/遥测 | ✅ 随 8890 约定已生效 |

## 已知偏差 / 风险

- **双机不锁频**(上游要求 `nvidia-smi -lgc 0,2200` 双机一致):worker 无免密 sudo,无法锁;
  两卡同为 3003 上限自由加速,等价条件满足。若出现双卡节奏失配,补 worker sudo 后再锁。
- **量化无 ppl/KL 公开**(EAQ v1 model card 自述),精度需自验,不可沿用旧 checkpoint 结论。
- 内存紧张:每 rank 权重 98.9GiB + MIN_AVAIL_GIB=112 + memguard 2.5GiB 底线;我们的 head
  同居负载比官方测试机更重,**512K 窗口下 head 最低余量官方实测 2.67GiB**——长 prompt 前
  看 memguard 日志;9 月旧栈的 prefill 崩溃史必须用新栈重新门禁。
- Engram 必须双机本地盘:NFS 读会掉 prefill 3 倍(70×4KiB 随机行/轮)。

## 切换与回滚

- 切换:`bash ~/project/LLM/profiles/20261111-tf-ds41-1017/active-profile.sh`
- 回滚 GLM:`bash ~/project/LLM/profiles/20261009-tf-miaai-v110/active-profile.sh`
  (互斥对偶已更新:gb10 全部 23 个带停止列表的 profile + 工作区 17 个副本均含本 profile 的 compose-down)
