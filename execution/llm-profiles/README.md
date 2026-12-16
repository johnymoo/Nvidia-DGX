# gb10 ~/project/LLM 模型 profile 机制（2026-09-25）

工作区正本：`execution/llm-profiles/`；部署位置：`gb10:~/project/LLM/`。

## 布局

```
gb10:~/project/LLM/
├── bin/llm-common.sh      # llm_stop_all / llm_record_active / llm_status
├── ACTIVE                 # 纯文本：最近激活的 profile + 时间戳 + boot_id（重启后可读）
├── ACTIVE_DIR -> profiles/<name>/
└── profiles/
    ├── 20260925T<HHMM>-prod-20260921-final/   # 09-21 终态生产快照（回滚目标）
    ├── 20260925T<HHMM>-b1-baseline-roce/      # + B12X_ROCE_HCA（G3）
    ├── 20260925T<HHMM>-b2-mnbt2048/           # + MNBT 2048（G1）
    ├── 20260925T<HHMM>-b3-adaptive-k/         # + adaptive-k spec config（G2）
    │   ├── active-profile.sh                  # 互斥激活：停全部栈→装 files/→start-nvfp4→记 ACTIVE
    │   ├── files/                             # glm-5.3-flash.yaml（必）、launch-cluster.sh（可选）
    │   └── results/                           # 该 profile 的 bench JSON + boot 日志摘录
```

## 规则

1. **互斥**：`llm_stop_all` 依次停 NVFP4（hardened stop，含 RDMA 收割等待）→ EXL3
   容器 → dspark DS 栈，然后校验 8890/18888 端口清空，不清空则拒绝激活。
2. **单启动入口**：启动一律走 profile 的 `active-profile.sh`（内部用
   `~/glm53-nvfp4-eval/start-nvfp4.sh` 的收割等待 + 权重校验逻辑），不直接 compose up。
3. **重启后溯源**：`ACTIVE` 是持久文件（含 boot_id），重启不丢；`bash bin/llm-common.sh`
   之外的查询用 `source bin/llm-common.sh && llm_status`。重启后**不会自动拉起**——
   需手动重跑 `ACTIVE_DIR/active-profile.sh`。
4. 新 profile = 复制目录、改 `files/` 里的差异文件、不改动脚本本体。

## 与验证计划的对应

见 `planning/02-working/2026-09-25-glm53-nvfp4-concurrency-validation-plan.md`：
B1/B2/B3 顺序执行、中途不回产线；全部完成后按结果推荐并激活最终 profile。
