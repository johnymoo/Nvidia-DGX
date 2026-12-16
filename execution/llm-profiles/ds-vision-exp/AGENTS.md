# ~/project/LLM — GB10 模型 profile 机制（操作规则）

任何在本机切换/启动推理服务的 agent 或人，**必须**遵守：

## 铁律

1. **单一启动入口**：一切模型启动走
   `bash ~/project/LLM/profiles/<name>/active-profile.sh`。
   禁止直接 `docker compose up`、直接跑各栈自己的 start 脚本、直接 `docker start`
   旧容器——那些路径绕过互斥检查，会造成两套引擎抢同一 GPU/内存
   （2026-09-25 实证：EXL3 worker 容器残留把 NVFP4 的 NCCL 初始化饿了 19 分钟）。
2. **互斥由脚本保证**：active-profile.sh 会停掉所有已知推理栈
   （NVFP4 → EXL3 head+worker（含 ssh 到 worker）→ dspark DS）并校验
   8890/18888 端口清空，清不空就拒绝激活。不要手工"帮它"停一半。
3. **切换 = 激活另一个 profile；回滚 = 重新激活原 profile**。所有 profile 见
   `ls ~/project/LLM/profiles/`。各 profile 的 files/ 内含其配置快照，
   激活时会覆盖回各栈的权威位置。
4. **重启后不会自启**。`ACTIVE` 文件（含 profile 名 + 时间戳 + boot_id）持久
   记录"上一次用的是哪个"，重启后查看它并手动重新激活：
   `bash ~/project/LLM/ACTIVE_DIR/active-profile.sh`。
5. **新 profile 的做法**：复制现有目录 → 改 `files/` 里的差异文件 →
   `results/` 留给基准数据。不要改 `bin/llm-common.sh` 除非同步了工作区正本
   （Shili workspace `execution/llm-profiles/`）。

## 当前 profiles（2026-09-25）

| profile | 栈 | 端口 | 状态 |
|---|---|---|---|
| `20260925T1511-b3-adaptive-k` | **生产**：GLM-5.3-Flash-NVFP4 + B12X + adaptive-k + RoCE 钉主口 + MNBT 2048 | 8890 | active（推荐默认） |
| `20260925T1508-prod-20260921-final` | GLM NVFP4，09-21 终态（无 RoCE 修正/无 adaptive-k） | 8890 | 回滚点 |
| `20260925T1509/1510/1544-*` | B1/B2/b3b 实验 boot | 8890 | 存档证据 |
| `20260925T1715-exl3-450k-retention` | MiaAI EXL3 kit #263 + retention 0/0，500k（结构化生态位，未升级路由） | 18888 | 可切换 |
| `20260925T1935-ds-vision-exp` | DeepSeek-V4-Flash-Vision-Exp（DSpark fork，2026-08→09 原生产） | 8890 | 可切换（未 boot 验证，见下） |
| `20260925T2035-ds41-exl3` | DeepSeek-V4.1-Flash EXL3 2.9bpw（MiaAI DS4.1 kit，300k，MNBT 1536，09-17 已验证） | 18890 | 可切换；**worker 权重在 x570，首 boot 前需 rsync 恢复 ~414G（命令在脚本里，缺权重要 fail-closed）**；>32k prefill 需阶梯复测（纸面推演见其 results/PAPER-EVAL-20260925.md） |

## 开窗切换的固定流程

1. （可选）pre-flight：`source bin/llm-common.sh && llm_status`
2. `bash profiles/<目标>/active-profile.sh`
3. 看 boot 日志（/tmp/nvfp4-serve.log 或 /tmp/exl3-serve.log 或
   /tmp/dspark-serve.log），health 探测对应端口
4. NVFP4 系 boot 后烟测：count-200 accept/step ≤3.0 ⇒ 重启（健康带 4.0–4.7）
5. 窗口结束回生产：`bash profiles/20260925T1511-b3-adaptive-k/active-profile.sh`
   （注意 NVFP4 冷页缓存 boot 比热启动慢很多，属正常）

配置/证据链的权威文档在 Shili workspace
`planning/02-working/`（bottleneck/EXL3/验证计划等）与
`planning/03-core/`（runbook、AB 台账）。
