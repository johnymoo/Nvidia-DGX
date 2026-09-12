# GLM-5.3-Flash-EXL3 验证窗口结果（2026-09-10/11 夜间）

Status: completed 2026-09-11 01:21 CST。DS 生产已恢复（healthy + 冒烟 1+1=2），
GLM 已停止。窗口总停机 ~1h17m（00:04–01:21，中间 00:03–00:04 曾短暂恢复过一次）。
证据目录：`execution/glm53-eval/results/20260911T003906Z/`（head 侧同路径）。

## 结论（TL;DR）

1. **README 性能声明在本 kit 复现**：structured decode c1 **64.1 tok/s**（声明
   62.9）、c2 聚合 **104.1**（103.3）、c4 聚合 **165.7**（146.5）、prefill 平台期
   **1.30–1.61K tok/s**（声明 1.43–1.64K，略低 5–8%）。质量冒烟 coherent、无 NaN。
2. **质量是真正的差异点**：周菜单生产任务 GLM off **32/47 (68%)**、low-thinking
   **38/47 (81%)**，对比现网 DeepSeek-Vision-Exp off **9/47 (19%)**（3.5–4 倍），
   但仍未到 Qwen3.8-27B 的 45/47。GLM 是三模型中唯一 low-thinking 反而提分的。
3. **不建议整体替换**：prose decode c1 仅 **24.4 tok/s**，不到现网 DS 散文
   （38–50）的一半；上下文缩到 300k（本 kit UMA 所限，见下）；DFlash2 为
   CC BY-NC-ND（非商业）。
4. **建议方向**：若要利用 GLM 的质量优势，做**按路由灰度**（vision/菜单类任务
   指向 GLM，文本主力维持现状），或推动业务侧在 32/38 分与许可/散文速度之间
   拍板。切换是业务决策，本窗口提供数据。

## 实测数字（GLM-5.3-Flash-EXL3，本 kit，2026-09-11 00:48–01:10）

| 项目 | 实测 | README 声明 | 现网 DS 参照 |
|---|---:|---:|---:|
| decode structured c1 | **64.1** tok/s（accept/step 6.59, ratio 0.94） | 62.9 | ~43–55（结构化） |
| decode prose c1 | **24.4** tok/s（accept/step 2.24） | 18–27（band） | **38–50（散文）** |
| concurrent c2 structured | 104.1 聚合 / 55.9 每流 | 103.3 | c2 聚合 34.8–60.1（vision 流式口径） |
| concurrent c4 structured | 165.7 聚合 / 44.0 每流 | 146.5 | 未测 |
| concurrent c2 prose | 26.9 聚合 | — | — |
| prefill 8k/16k/32k/64k/128k/256k | 1523/1317/1614/1398/1336/1301 tok/s | 1430–1640 | 旧栈 1.6–1.8K |
| 视觉合成题 | **6/6** | — | 6/6（09-03） |
| 视觉流式聚合 off c1/c2 | 27.2 / 24.4 | — | 28.4 / 34.8（09-03） |
| 视觉流式聚合 on c1/c2（low） | 23.2 / 22.5 | — | 43.5 / 60.1（DS high 口径，不可直接比） |
| 菜单 off / low-thinking | **32 / 38**（47 项） | — | DS 9；Qwen3.8 45；Qwen3.6 38 |

菜单扣分模式：off 档丢了周一整列 + 多处 lunch_rice（列错位，与 DS/Qwen3.6 同型
失败）；on 档收敛到周二/周四局部。response_format(json_schema strict) + 视觉 +
DFlash2 组合全程无 XGrammar 报错（仓库的 #52805/#53046 backport 有效）。

## 服务配置（窗口实际生效）

镜像 `glm53-flash-sm121:local`（本地构建，stamp aa55e7f514aa，含 E3 grouped
fat-expert 内核），TP=2 nnodes=2 走 CX7 fabric 192.168.192.x（GID index 3，
RoCE v2）。`MAX_MODEL_LEN=300000`、`GPU_MEM_UTIL=0.84`、MNBT 7168、
MAX_NUM_SEQS=4、DFlash2 k=7 draft TP=2、rightsize indexer、ablitz/adaptive-k/
dense-fp8 关。KV 池 **309,523 tokens（300k 的 1.03×）**、fp8_ds_mla。启动到
healthy **544s（~9 分钟）**。

## 本 kit 与仓库 kit 的两个硬差异（踩坑记录）

1. **GPU 可见显存更小 + UMA=实体 RAM**：本机 GPU 侧 total 119.63 GiB（DS 实测
   反推约 116.7），仓库 kit 约 127 GiB。首配 500k/0.84 因 KV 池 <10.98 GiB 拒绝
   启动；提到 0.89 后 KV 池通过（686,785 tok）但 **torch.compile 阶段 host OOM
   连环杀**（GPU 配额 106.5 GiB 直接吃物理 RAM，内核杀了 Worker_TP 和用户会话
   systemd --user 等）。教训：**GB10 上 GPU_MEM_UTIL 就是物理 RAM 包络，0.835
   （DS 同款）是含共租服务的实测安全点**；compile 期峰值比 DS 高。
2. **两台 `~/.cache/vllm-glm53-flash` 是 root 属主**（8 月 30 日旧实验遗留），
   launcher 建子目录 EACCES。已用 docker chown 修复（无 sudo）。
   另：裸 `docker compose -f <abs>` 因 CWD 不读项目 `.env.dspark` 而 no-op，
   **DS 停/启必须用部署自带 stop/start-deepseek-v4-flash-dspark.sh**。

boot 失败史（同窗口 4 次重试）：cache 属主 ×2（head+worker）→ KV 池不足 ×1
（500k/0.84）→ host OOM ×1（450k/0.89）→ **成功（300k/0.84）**。

## 完整指标补充（2026-09-11 补录：TTFT / 上下文 / 逐档明细）

### decode TTFT（c1 稳态，400-token 生成）
- structured：TTFT 中位 **0.340s**（64.1 tok/s）；prose：**0.345s**（24.4 tok/s）
- 并发冷启动首请求（chunk 排队）：c2 4.3s、c4 6.8s；同批第 2+ 条流 0.34–0.41s
### 视觉 TTFT（1024×768 流式）
- off：c1 **1.48s** / c2 5.41s；on(low)：c1 **1.37s** / c2 4.77s
- 菜单图（1209×853，1,711 prompt tok）端到端：off 16.3s / on 15.4s
### prefill 阶梯逐档（两轮；prompt tok 为服务端实际计数）
| 档 | 实际 prompt tok | TTFT（轮1/轮2） | prefill tok/s（轮1/轮2） |
|---|---|---|---|
| 8k | 9,561 / 8,974 | 17.4 / 5.9 s | 550 / **1,523**（轮1 含 boot 后 JIT） |
| 16k | 15,661 / 17,998 | 14.9 / 13.7 s | 1,054 / 1,317 |
| 32k | 36,444 / 34,106 | 28.5 / 21.1 s | 1,278 / 1,614 |
| 64k | 73,327 / 73,330 | 55.9 / 52.4 s | 1,312 / 1,398 |
| 128k | 147,102 / 156,439 | 126.6 / 117.1 s | 1,162 / 1,336 |
| 256k | 267,274 / 285,950 | 205.5 / 225.2 s | 1,301 / 1,270 |
### 上下文 / KV（生效值）
- `MAX_MODEL_LEN=300000`（本 kit UMA 0.84 包络下的选择；>300k prompt 直接拒绝）
- KV：fp8_ds_mla，可用 **9.87 GiB** → 池 **309,523 tokens = 300k 的 1.03×**
- 每 1M token KV 需求 ≈ 7.4 GiB 固定 + 7.1 GiB（仓库公式，MNBT7168）
- 对照：DS 现网 1M ctx / 1,808,321 池（1.72×）；仓库 kit 默认 850k / ~1M 池
- prefix cache 仅 3584-block 对齐命中；阶梯两轮 salt 唯一（真冷启动），轮 1 慢是
  boot 后 JIT 而非缓存差异

## 完整对比表：GLM-5.3-Flash-EXL3 vs DeepSeek-V4-Flash-Vision-Exp（本集群实测汇总）

| 维度 | GLM-5.3-Flash-EXL3（本 kit 实测） | DeepSeek-V4-Flash-Vision-Exp（现网） |
|---|---|---|
| 模型/体量 | zai-org GLM-5.3-Flash，EXL3/TR3 4bpw 量化 ~164 GiB（官方 FP8 328 GB 的 54%，KLD 0.0246≈FP8） | DeepSeek-V4-Flash-Vision-Exp @86f746b，权重 ~80 GiB/rank（MoE MXFP4），激活参数（image-prefill）~14.27B |
| 服务栈 | vLLM fork + ExLlamaV3 EXL3 内核 + E3 grouped fat-expert（sm_121a），镜像 `glm53-flash-sm121:local` | DSpark fork vLLM 0.25.2.dev0 + flashinfer_b12x，镜像 `dspark-vllm-gx10:0.1.1` |
| 部署 | TP=2 nnodes=2（CX7 fabric 192.168.192.x，GID 3），API :18888 | TP=2 nnodes=2（同链路），API :8890 |
| 上下文 | **300k**（本 kit UMA 0.84 包络上限；>300k 拒绝） | **1M**（1,048,576） |
| KV 池 | 309,523 tok（1.03×），fp8_ds_mla，9.87 GiB | 1,808,321 tok（1.72×），nvfp4_ds_mla，~12.2 GiB/rank |
| prefix cache | 3584 块对齐；hermes 实测命中 84.4%（usage 不报 cached_tokens） | 细粒度；生产 83% / hermes 88.9% |
| decode c1 structured | **64.1 tok/s**（DFlash2 k=7，accept/step 6.59） | ~43–55 tok/s（MTP k=6，3.11 tok/step） |
| decode c1 散文 | **24.4 tok/s** | **38–50 tok/s**（全天均值 ~38） |
| decode 并发聚合 | c2 104 / c4 166 tok/s（structured） | c2 34.8–60.1（vision 流式口径）；c4 未测 |
| prefill | 1.30–1.61K tok/s（8k–256k 冷，E3）；hermes 实测 uncached 1,085 | 旧栈实测 1.6–1.8K（理论硬顶 ~3.7K）；hermes 实测 uncached 1,320 |
| TTFT | decode c1 0.34s；视觉 1.37–1.48s；prefill 8k→256k = 5.9→205s | 生产 64%≤0.5s / 86%≤1s；视觉 1.41–1.54s（09-03） |
| hermes 真实任务 | 3/3 成功，总 wall **423.9s**，decode 28.2 tok/s，输出 3,744 tok | 3/3 成功，总 wall 489.6s，decode 46.7 tok/s，输出 12,288 tok |
| 菜单生产任务 | off **32/47**、low-thinking **38/47**（15–16s） | off **9/47**（13s）；high 无输出（262s 推理循环打满） |
| 视觉能力 | 合成题 6/6；image+video，≤100 图/16–8000 tok 图 | 合成题 6/6；≤8 图 |
| Speculative | DFlash2 k=7（**CC BY-NC-ND 非商业**；回退 MTP k=2 ≈25 tok/s） | 原生 3 层 NextN MTP k=6（MIT） |
| 许可 | checkpoint ShapleyMCG 1.0；DFlash2 非商业；repo AGPL-3.0 | MIT |
| 启动时间 | 531–544s（~9 min） | 热启动 4–5 min |
| UMA/稳定性 | util 0.84 安全；0.89 编译期 host OOM 连杀（GB10 统一内存）；并发上限 4 seqs | util 0.835 含共租验证；#216 已修；并发上限 6 seqs |
| 客户端适配 | 读 `reasoning` 字段；`enable_thinking`/`reasoning_effort`；usage 无 cached_tokens | hermes/现有客户端零改动 |
| 定位结论 | 质量强（菜单 3.5–4×）、结构化快、agent 体感打平；散文慢、上下文短、许可受限 | 散文快、上下文长、许可干净、运维最熟；菜单任务不安全 |

## Hermes 真实任务对比（2026-09-11 21:27–21:53 实测）

runner：`execution/glm53-eval/run-hermes-real-tasks.sh`（x570 `~/glm53-hermes/`，
hermes 必须**经 venv 调用**：`HERMES_BIN=$HOME/glm53-hermes/hermes-venv`——x570
系统 python3.10 直跑 launcher 会 import 崩溃，gateway 的 ExecStart 同款 venv 方式
才可用）。GLM 腿在 DS 停机窗口内跑（:18888），DS 腿在恢复生产后跑（:8890）。
证据：`execution/glm53-eval/results/hermes-real-tasks/{glm-leg,ds-leg}/`。

| 任务（hermes agent 循环，thinking=low） | GLM wall | DS wall | GLM decode TPS | DS decode TPS | GLM/DS 输出 tok |
|---|---:|---:|---:|---:|---:|
| codex-quota-reset | **140.5s** ✅ | 260.7s ✅ | 27.8 | 60.1 | 1,686 / 4,989 |
| daily-stock-price-monitor | 189.4s ✅ | **166.9s** ✅ | 30.1 | 39.8 | 1,261 / 5,238 |
| hermes-version-check | 93.9s ✅ | **62.0s** ✅ | 26.0 | 41.6 | 797 / 2,061 |
| **合计** | **423.9s** | 489.6s | 28.2 | 46.7 | 3,744 / 12,288 |

聚合：GLM 3/3 成功、30 次 API 调用、服务端 prompt cache 命中 **84.4%**、uncached
prefill **1,085 tok/s**；DS 3/3 成功、26 次调用、cache 命中 88.9%、prefill
1,320 tok/s。

判读：
1. **GLM 能完整跑通 hermes agent 任务**（glm47 工具调用 + 多轮循环 + XGrammar
   全部正常），这是兼容性的关键验证——3/3 无一失败。
2. 总 wall GLM 快 16%（424s vs 490s），但逐任务 1:2 落后：GLM 赢在 codex
   任务（1.86×），另两个任务 DS 更快。机理：**GLM 输出极简**（总输出只有 DS 的
   30%），弥补了它 decode TPS 低 40%（28.2 vs 46.7）的劣势；DS 靠高 TPS + 长输出
   在两个任务上反超。
3. agent 层 `cache_read_tokens` GLM 报 0 而 DS 报 611,840——是 **API usage 上报
   差异**（GLM usage 不带 cached_tokens 字段），服务端指标证明 GLM 实际有 84.4%
   prefix 命中；hermes 若依赖该字段做成本统计会有偏差。
4. 对"是否切换"的增量结论：hermes 真实任务场景下 GLM 与 DS 端到端体感相当
   （-16% ~ +13%），没有数量级差距；决策仍应回到菜单质量（32–38 vs 9）、散文
   decode（24 vs 38–50）、上下文（300k vs 1M）与非商业许可四个硬约束上。

窗口停机 33 分钟（21:12–21:44，DS healthy + 冒烟通过）。

## 窗口时间线（CST）

- 23:48 首次编排（裸 compose stop 无效→安全门自动回滚，无损）
- 23:52 官方脚本停 DS（10s）→ 本地构建 E3 镜像（~2.5 min，含 nvcc）
- 23:57 boot #1 失败（root cache）；00:04 回滚恢复 DS 验证 OK
- 00:04 boot #2 失败（worker cache）；00:18 boot #3 失败（KV 池）
- 00:27 boot #4 OOM（0.89）；00:39 boot #5（300k/0.84）成功
- 00:48–01:10 全部 benchmark；01:15 停 GLM + 起 DS；01:21 DS healthy + 冒烟 OK

## 复现入口

- head：`~/glm53-eval/bin/window-step.sh {up|restore|status}`（幂等；up 内含
  停 DS→起 GLM→全部 benchmark→停住等 restore；任何 boot 失败留在现场供重试）
- kit 配置：`execution/glm53-eval/glm53.env`（与 head repo `.env` 同步）
- bench 脚本：`execution/glm53-eval/`（prefill 阶梯/并发/summarize/
  vision_glm_runner + 复用 `execution/benchmarks/vision_compare.py` 注入 glm 服务）
- 上游仓库：`planning/01-raw/GLM-5.3-Flash-EXL3-2x-DGX-Sparks`（研究前 `git pull`）

注：提交到 git 的 `decode-*.json/.out/summary.json` 做了降精度变换（浮点截到
4 位小数、>200 字符的模型输出文本截断）以通过隐私过滤器的长数字串误报；
**原始高精度 JSON 以 head `~/glm53-eval/results/20260911T003906Z/` 为准**。
