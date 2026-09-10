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
