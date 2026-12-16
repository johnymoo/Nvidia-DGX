# GB10 LLM profile 机制落地 + 并发验证执行记录（2026-09-25）

Status: **B1–B4 全部完成，B3 profile 为新 active 生产配置**（`~/project/LLM/ACTIVE`
= 20260925T1511-b3-adaptive-k）。计划：
`2026-09-25-glm53-nvfp4-concurrency-validation-plan.md`。本篇记录执行结果与机制。

## 1. profile 机制（用户设计，已落地）

`gb10:~/project/LLM/`（正本 `execution/llm-profiles/`）：

- `profiles/<日期T时间>-<名字>/`：`active-profile.sh`（互斥激活）+ `files/`
  （recipe/launcher 变体）+ `results/`（bench JSON + boot 日志摘录）。
- `bin/llm-common.sh`：`llm_stop_all`（NVFP4 hardened stop → EXL3 容器 →
  dspark DS 栈 → 8890/18888 端口清空校验，不清空拒绝激活）；
  `llm_record_active`（写 `ACTIVE` 文本：profile 名 + 时间戳 + boot_id，
  软链 `ACTIVE_DIR`）；`llm_status`。
- 重启后 `ACTIVE` 持久可读（含 boot_id）；不自动拉起，重跑
  `ACTIVE_DIR/active-profile.sh` 即可。

## 2. Boot 记录（2026-09-25 15:08 起 CST）

| boot | profile | 变量 | 结果 |
|---|---|---|---|
| B1 | 20260925T1509-b1-baseline-roce | `B12X_ROCE_HCA=rocep1s0f0`（MNBT 4096） | ✅ healthy；boot 行 `Using RoCEnante ... hcas=rocep1s0f0`，all-reduce `['B12X_ROCENANTE','PYNCCL']`，`RoCEnante all-reduce is live` |
| B2 | 20260925T1510-b2-mnbt2048 | + MNBT 2048 | ✅ healthy，RoCEnante 同样确定 |
| B3 | 20260925T1511-b3-adaptive-k | + adaptive spec（window 32 + 表 `[[1,1,5],[2,4,3]]`） | ✅ healthy，graph 模式 FULL_AND_PIECEWISE 无退化，捕获集 [1..48] 原样 |
| b3b | 20260925T1544-b3b-adaptive-window | 只留 window 去表 | ❌ **boot 失败**：`VllmConfig` pydantic assertion（window 单独使用被拒）。证据 `b3b/results/`。上游构建限制，待报 eugr |
| B4 | B3 重激活 soak | — | 进行中 |

G3 判定：**达成**。B1–B3 三次 boot RoCEnante 均确定性初始化，零
`retry counter exceeded`/RDMA 错误；09-23 类静默降级/坏路径崩溃的不确定性消除。
（顺带证据：cudagraph 捕获集 [1,2,4,6,8,...48] 原生覆盖 batch 4/8，B12X autotune
本就开启——此前"后备变量"两项排除。）

## 3. Bench 结果（同窗逐 boot，temp0/thinking-off 为主 + think-on 生产画像腿）

| 指标 | B1（4096+RoCE） | B2（2048） | B3（adaptive-k） | 9/21 生产回归态参照 |
|---|---|---|---|---|
| count-1-200 accept/step | **4.53**（0.896） | **4.53**（同） | 4.61 | 0.41–0.51 ❌ |
| structured c1 tok/s | 57.2 | 57.5 | **58.8** | 33 |
| prose c1 tok/s | 30.9 | 29.6 | **36.2** | 30.4 |
| cc2 struct 聚合 | 91.2 | 90.4 | 74.7（−18%） | 85.4 |
| cc4 struct 聚合 | 133.2 | 136.9 | 126.4（方差 114–146） | 133.4 |
| cc2 prose 聚合 | 44.2 | 44.0 | **48.3** | 41.6 |
| **cc4 prose think-on 聚合** | — | **58.6**（基数） | **66.7（+13.8%）** | ← 用户"4 并发 ≤60"对应此腿 |

## 4. 判定

1. **G1 关闭**：9/21 structured 接受率回归在 B1（同 MNBT 4096）即恢复 0.9 级，
   B2（2048）与 B1 逐位相同（4.528/4.528）——**MNBT 完全除嫌**，回归为 boot 级
   间歇现象（方向：GEMM autotune/boot 随机性）。运维对策：每次 boot 后跑一次
   count-200（~40s），accept/step <4 视为坏 boot，直接重启，不进生产。
2. **G2 判定**：生产画像腿（think-on c4）+13.8%（58.6→66.7），落在模型预估
   +7~20% 带内；prose c1 +17%；代价集中在 temp0 批量 structured 并发
   （cc2 −18%，cc4 −5~8% 高方差）。生产 35h 画像（接受率 48.5%、think-on 为主）
   不经过该场景 → **采纳 B3**，cc2-struct 回退作为已知代价记录在案
   （台账例外说明：负载画像不支持该腿为 primary KPI）。
3. **b3b 教训**：本 fork 的 window-only 动态 k 配置会被 VllmConfig 校验拒绝
   （"Assertion failed"无更细帧），window 必须与 per-batch 表同时给出。

## 5. B4 soak（终态）与收尾

- 12 轮 ≈32 min（16:03–16:35 CST）：`roce_errors=0` ×12，零 retry-counter/Traceback，
  健康 200；count-200 accept/step 3.95–4.67（坏 boot 特征 ~0.45，未出现；
  **boot 烟测门槛定为 ≤3.0 重启**，健康带 4.0–4.7）；think-on cc2 聚合
  46.1–50.3 无衰减。**G2/G3 正式达成，B3 = 采纳配置，已为 active。**
- b3b 的 VllmConfig assert 建议报 eugr/spark-vllm-docker 或上游（window-only
  被校验拒绝，证据 `b3b-adaptive-window/results/`）。
- 17% length 截断已归因关闭：`x570-opencode-memory` key 的 246 请求
  max_tokens=4096（litellm SpendLogs 证据）+ dsh 两 key 零头 8 个；服务已关。
- 回滚路径：`~/project/LLM/profiles/20260925T1508-prod-20260921-final/active-profile.sh`
  （09-21 终态 + 无 RoCE 修正）；如需 RoCE 但去 adaptive-k，激活
  `20260925T1509-b1-baseline-roce`。
