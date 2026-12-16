# Profile: 20261009-tf-miaai-v110(已上线,compose 启动)

## 定位

MiaAI TF 配方 **v1.10**(release commit `7d42f90`,2026-10-08)+ 本地 0100,
镜像 `tensorfold-glm53:v0.6.0-miav110`(sha256:a85bce3c…,tf.patches=88550448079a),
权重不变:官方 gated ablit `Mia-AiLab/GLM-5.3-Flash-EXL3-4bpw-TensorFold-Ablit@57edefd2`。

**升级动机**(上游核查 2026-10-09,v1.8 `33b50fd` 之后 58 commits,v1.9/v1.9.1/v1.10 三版):

- **0085 长上下文 decode**:DSA indexer split 选择修后,上游 3-Spark 实测 35k/226k/590k
  decode 182.6→203.0 / 111.2→191.0 / 66.2→184.4 tok/s,逐位一致——本机验证见下表(**+31~41% @35k**)。
- **0086 长上下文冷 prefill**:indexer prompt scoring 一行 32 块/program,226k 冷 prefill
  138.3→126.6s;本机 35k 冷 prefill 24.6→17.4s(**−29%**)。
- 0084 Anthropic Messages API(TF 0.6.3 backport)、0094 chunked request body、
  0095 饱和 429+Retry-After 前置到 200 之前、0093 Responses include。
- 0088 spill tier / 0089 kept-state 字节预算+每会话配额 / 0097 `TF_GLM_CACHE_SHARE_PCT`
  (均默认关,后续按需开);0096 `TF_GLM_EFFORT_TAIL`(opt-in,mode 切换缓存 0%→99-100%,待单独评估)。
- v1.10 launcher 双 rail 探测(#66/#88 RoCE `vendor_err 0x81` 首连失败——与我们 start 脚本
  加固 789858b 同类,本 profile 用 compose 不经 start.sh,后续 compose-up 可借其探测逻辑)。
- **NUCLEUS_UNION=1 成为上游默认**(issue #91:默认采样全词表 CPU sort 致 ~15 vs ~58 tok/s)。
  本机 v18 实测该问题不成立(DFlash2+copy 起草摊薄采样开销,采样 62.8 ≈ greedy 路径同量级),
  但我们 compose 不走 config.sh,已在 `compose/tf-rank.env` 显式补 `TENSORFOLD_NUCLEUS_UNION=1`
  对齐上游默认;420 draws 逐位一致(上游 exact 测试),无行为变化。

**许可注记(2026-10-09 核查)**:上游 README 明确 DFlash2 drafter 为 CC BY-NC-ND 4.0
(仅限非商业);用户确认对本部署无影响。规避路径:`DRAFTER=mtp`(checkpoint 自带 MTP head,
代价 decode −5~10%)。ashhart/TensorFold 引擎本体已发 v1.0.x(Zig 引擎),尚无 GLM/EXL3 支持,
配方仍钉 0.6.0 引擎;#442(mojibake fixture)上游挂起等 GLM 上 Zig,与本 profile 无关。

## 本地适配(与 v18 相同三件套 + 改号)

- `~/project/glm53-miaai-tf-v110/scripts/prepare.sh`:tsinghua pip index + 离线优先
  (上游 prepare.sh v1.8→v1.10 零变化,v18 工作副本直接复制)
- `patches/0100-server-stream-usage-chunk.patch`:**原 0090 改号 0100**(上游 v1.9/v1.10
  占用 0084-0097,0090=expert launch order)。上游新增 http.py 补丁(0084/0088/0094/0095)
  的 hunk(@@ 8/65/101/111/152/248)均不触及本补丁目标区(~189 行 finish chunk),带偏移应用成功;
  电池 0100 usage chunk 腿 PASS(cached=448 与 v18 逐字同)。引擎仍 0.6.0,继续保留。
- `scripts/local.sh`:MODEL_ID/REVISION=官方 ablit@57edefd2 + `IMAGE=miav110` +
  PARALLEL=8 + HF_TOKEN(gated;仅 prepare 下载用)
- `compose/tf-rank.env`:v18 固化值全保留,+ `TENSORFOLD_NUCLEUS_UNION=1`(双 rank 已验证生效)

## 验证套件(2026-10-09,THINKING=0 口径,vs v18 同口径;含两个新增测试项)

| 项 | v110 | v18 | 结论 |
|---|---|---|---|
| 0054 特性 | 5/6;A3"FAIL" | 5/6 | 同款 A3(0079 canvas 缓存预期行为),非回归 |
| 0100 usage chunk(原 0090) | PASS(cached=448) | PASS(同) | 改号补丁在 v1.10 基底功能等价 |
| v14_features | P2 FAIL(THINKING=0 前提不成立),余 PASS | 同 | 已知非回归 |
| 61k 大 prompt | B1 冷 29.45s → B2 1.04s → B3 0.31s(cached 60,992) | 29.97 / 1.03 / 0.31 | 持平 |
| 0077 kept-cap 探针 | 新会话 TTFT 0.29s vs 冷 0.94s(ratio 0.31)PASS | 0.29 vs 0.93(0.31) | 持平 |
| decode c1(greedy) | 53.9 tok/s(×3 一致) | 54.3 | 持平 −0.7% |
| **decode c1 采样(新增测试项,temp1/top_p.95)** | 62.3–62.7 tok/s | 62.8–62.9 | 持平;NUCLEUS_UNION=1 无回退 |
| **decode 35k(新增测试项,1 到 200 报数)** | **107.9 冷 / 107.7 暖 tok/s** | 82.2 冷 / 76.4 暖 | **+31% / +41%(0085 收益确认)** |
| **35k 冷 prefill TTFT(新增测试项)** | **17.36s** | 24.61s | **−29%(0086 收益确认)** |
| cc8 prose(暖) | 228.5 / 282.7 / 204.9 agg | 229.1 / 282.8 / 284.2 | 前 run 逐位级持平;run3 双侧均噪声 |
| cc4 prose | 100.7 / 101.9 / 180.2 agg | 139.4 / 140.8 / 140.5 | 噪声大(best 180 vs 141);cc8/单流均持平,判池态噪声,观察项 |
| 双 rank 日志 | 0 NCCL/OOM/fatal;无 NaN,coherent | — | 干净 |

- 启动本身:compose 起 296s 就绪(新 patches hash 内核编译含在内),SPLIT=1 首连未触发重试;smoke OK。
- /health 新增 `kept_bytes`(2.83 GiB/30 states ≈ 94.5 MiB/state,与上游 ~91 MiB 一致)、
  `kept_bytes_cap`、`kept_mix`(0089)。
- 证据(gb10 `~/ablit-eval-20261005/`):`battery-v110.log`、`probe-0077-v110.log`、
  `results-v110-{decode-c1,decode-sampled,decode-35k,cc8-prose,cc4-prose}.json`;
  v18 侧基线(切换前现网采集):`results-v18-{decode-sampled,decode-35k}.json`。

## 已知差异 / 待观察

- **2026-11-07 benchmark 事件**:按用户指示切到 1104 原生引擎实测(全口径落后 + kept-state
  共享前缀复用缺失,详见 `../20261107-glm53-native-1104/PROFILE.md`),同日经用户确认回滚本 profile;
  回滚 145s 就绪,基线复核 decode c1 54.4 tok/s 持平。互斥列表已含 1104 stop-stack(双向)。

- **本地补丁编号再次撞号(2026-10-10 记,2026-10-29 更新)**:上游 main 在 v1.10 之后新增
  0098-0129(10-25 已 pin 镜像 `v0.6.0-789e8f3bdfa2`,123 patches,仍未打版本 tag),含
  `0100-glm-draft-prelaunch` 与本地 `0100-server-stream-usage-chunk` 撞号。live 镜像
  miav110 已构建、checkout 与镜像一致,不动;**下次升级(0098+ 批次)先把本地补丁改号 0130 起**。
- cc4 prose 本次中位数偏低(best 反超):与 v17→v18 换代时同类池态噪声,下轮 portal 例行观测确认。
- 0090(upstream)`TF_GLM_EXL3_DEC_ORDER=1`(+2.2% 单请求,位一致)未开——保持 v1.10 默认口径,
  后续可单独 A/B;`TF_GLM_EFFORT_TAIL`/`SPILL_GIB`/`TF_GLM_CACHE_SHARE_PCT` 同为 opt-in 未开。
- 乱码问题(EXL3-4bpw 自发字节化)上游未涉及,`MOJIBAKE_REPAIR` 保持 on;#442 上游挂起等 Zig 引擎。
- **原生引擎观察项(2026-10-16 记,例行检查时顺带看)**:ashhart/TensorFold Zig 引擎已迭代至
  v1.0.12(几乎日更),**GLM-5.3-Flash on CUDA(NVFP4 checkpoint,双 GB10 张量并行)已过 lane
  checks、前四层可 serve,完整 checkpoint 尚未跑通**(#804/#593,preview,需源码构建);GLM 在
  Mac 侧已有 vision/采样。一旦 GLM CUDA 转正,需评估原生引擎(NVFP4+MTP)对标现 EXL3 4bpw +
  DFlash2 配方栈,#442 亦随之正式出口。
- **配方仓 zig-engine 分支(2026-10-17 核查)**:`ENGINE=zig` 已设为分支默认(同一 EXL3 checkpoint,
  TensorFold v1.0.7 + MiaAI GLM 移植 patch 0001-0007 + AOT 捕获 cubins 311 个;TP=2 限定)。**尚无
  公开 benchmark 表**;定性:greedy 与 Python 引擎逐 token 一致(qual 58/61,tools_required 在 call
  opener 后有差异),**8 流 decode 仍低于 Python 引擎**,capture 缺口(MissingTritonVariant)与
  262k+ prompt TP 链路死锁近一周才修;qualified 路径 `--prompt-cache-gib 0`(无 kept-state 复用)。
  上游 #804(已并)同引擎 GLM **NVFP4** checkpoint 数字:32k prefill 20.5s(~1,595 tok/s,vs 本栈
  ~2,017)、greedy 无草稿 17.1-17.2 tok/s(本栈带 DFlash2 53.9,口径不同不可直接比)。
  **2026-10-19 重大更新**:ashhart/TensorFold **v1.1.0/v1.1.1** 已把 GLM-5.3-Flash 带上原生 CUDA——
  **原生 EXL3 算子**(`exl3.Dense`/`qlinear`/`experts.Grouped`,GB10 sm_121 测试过,GLM 是首个原生
  EXL3 family),**双 CUDA rank 直接读 Mia-AiLab 的 EXL3 checkpoint + DFlash2 草稿 + --vision(图/视频)**,
  结构化输出/工具调用/prompt logprobs 支持;v1.1.1 加 stepped serving(prompt chunk 与 decode 交错)与
  跨 rank 批量 fresh prompt(≤16 个/2048 行);**NVFP4 完整 checkpoint 也已由社区在双 GB10 TP=2 serve
  (#1040,1.1.0)**。**2026-10-23 更新**:v1.1.2 的 GLM CUDA 补上 **prompt 状态的预算内分页保存(#993,
  kept states 不再独占整个 context arena)**、TP rank 闲时休眠、TP=3 KDA 不均投影(TP=3 设备级
  qualification 仍 pending)、`TF_GLM_PROF` 诊断;配方 zig 分支(仍钉 v1.0.7)10-20~22 落地 **TP=4 环**
  (SPLIT=0/COMM=nccl,kernel set 582 项)+ patch 0012/0013,文档已给出可用的
  `--prompt-cache-gib 8` 路径(带 keep floor `TF_GLM_KEEP_HEADROOM_GIB=2`)——此前"qualified 路径无
  prompt cache"的缺口在分支侧已有答案。**仍无 GLM tok/s 公开数字**,分支未 rebase、未过完整
  qualification。**2026-11-01(v1.2.0)**:GLM EXL3 4bpw TP=3(三 GB10)已是实测配置(load
  268s→46s,trellis 跳过 L1 decode +2.3%);`--mtp-confidence` TP=3 decode 51.6→54.1 tok/s(TP=2
  上 code -3.7%,我们不开);XSFP4 双 GB10 加载 327s→51s——原生 GLM 绝对 decode 首次出现(54 tok/s
  @TP=3,量级已接近本栈)。**2026-11-06 重大更新:EXL3 Python 配方被官方 superseded**。新配方
  `MiaAI-Lab/GLM-5.3-Flash-DGX-Sparks-1104`(原 EXL3 仓 README 顶栏"everyone should use it"):
  原生引擎 TensorFold `f350cd3e`(≈v1.2.x 线)+ 105 patches,EXL3 4bpw@76c0b517 + DFlash2,
  PARALLEL=8/1M 窗口/8 流/DENSE=q8/HEAD=q8/ABSORB_MMA/prompt cache 3.6GiB,**含公开 benchmark**
  (docs/speed/RESULTS.md):sparkDash 官方口径 c1 47.8(T=0.7,thinking ON,TTFT 200ms);
  lab harness greedy prose c1 38.4 / 8 流 agg 105-106 / code c1 56.6;prefill 32K 1,801 tok/s;
  同 checkpoint 同日 A/B:原生 vs Python v0.6.0 = 39.1 vs 29.6(采样 c1,+32%)、4 流 75-78 vs
  68-71;greedy 4 流 v1.0.7 分支仍领先(89-95);W8A8 +10.5% 弃(1/10 答错);q4 dense 质量被拒。
  ⚠️ 其 harness 绝对数远低于本栈电池数(口径不同),只有"同 checkpoint 同日 A/B"可比。
  结论:切换候选条件凑齐(benchmark 表已出),1104 = 原生轨正式候选;本地化准备(ABLIT 权重 pin/
  端口/compose/电池移植)待用户批准后启动;A/B 仍需生产切换窗口。

## 切换与回滚

- 切换:`bash ~/project/LLM/profiles/20261009-tf-miaai-v110/active-profile.sh`
- 回滚(v1.8,compose 编排原样保留):
  `bash ~/project/LLM/profiles/20261006-tf-miaai-v18/active-profile.sh`
  (其停止列表已含 v110 compose-down,互斥对偶双向可用)
- 回滚(标准权重,防乱码兜底档):`bash ~/project/LLM/profiles/20261003-tf-miaai-v15-4bpw/active-profile.sh`
- 全部旧镜像/权重/profile/checkout 原样保留,回滚零下载零构建。
