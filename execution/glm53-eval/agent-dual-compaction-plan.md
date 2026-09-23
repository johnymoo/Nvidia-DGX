# Agent 双并发长上下文测试方案 v2（双长请求 + 跑到压缩）

日期：2026-09-21。v1（单增长阶梯 + 静态 sibling）见
`results/agentladder-nvfp4/` 与 working doc 2026-09-20/21 章节。

## 与 v1 的差异（用户需求）

1. **双并发长请求**：不再是"1 条增长 + 1 条固定体量 sibling"，而是 **N 条
   阶梯同时增长**——更贴近日常（两个真实会话同时在变长，竞争 prefill
   带宽、KV 容量与 decode 调度）。
2. **真实客户端跑压缩**：用 **pi**（非 codex）驱动真实 agent 会话，上下文
   一路叠加直到 pi 自动压缩（auto-compaction），观测压缩点行为与恢复。
3. 每次请求记录 **TTFT + response 总时长** + 引擎侧 cached_tokens。

## 两层测试（互补，都跑）

### Leg A — API 级合成阶梯（精确计时，主指标）

`bench_agent_context.py --agents N`（升级自 v1，默认 N=1 完全向后兼容）：

- N 条独立阶梯（各自 salt/历史/JSONL）并发增长，每步 +2k token 确定性
  filler，流式 SSE 记 TTFT / total / prompt_tokens / cached_tokens。
- 止步条件：`--target-tokens` 或悬崖护栏（连续 3 步 TTFT>150s）。
- 产物：`<label>-a{i}.jsonl`、`<label>-a{i}-summary.json`、合并 summary。

运行（上游参数栈 500k / KV 8G ≈ 995,876 tokens 池）：

    # 双增长 400k（2×400k=800k < 996k 池，安全主跑）
    python3 bench_agent_context.py --label dual400-upstream --agents 2 \
        --target-tokens 400000 --out results/agentladder-dual400-upstream
    # 对照：单增长
    python3 bench_agent_context.py --label solo400-upstream \
        --target-tokens 400000 --out results/agentladder-solo400-upstream
    # 可选压力（观察准入驱逐悬崖）：2×500k=1004k 略超池
    python3 bench_agent_context.py --label dual500-stress --agents 2 \
        --target-tokens 500000 --out results/agentladder-dual500-stress

预计用时：双 400k ≈ 20-40 分钟（并行互相拖慢即数据）；solo ≈ 一半。

### Leg B — pi 双 agent 跑到自动压缩（真实客户端，验收）

`run_pi_dual_compaction.py`（新）：

- N 个 `pi -p --mode json --session-id` 会话并发（pi 0.84.1，
  provider=private-llm → gb10:8890，模型 GLM-5.3-Flash-EXL3）。
- 每轮向每个 agent 注入 ~2k token 确定性"工具结果"（@file），上下文叠加；
  pi 的 models.json `contextWindow: 300000` ⇒ 压缩应发生在 ~240-300k。
- 每轮记录 wall；turn 级 input/output/cacheRead 从 pi 会话 JSONL 解析
  （新栈已开 --enable-prompt-tokens-details，cacheRead 应有真实值）。
- **压缩判定**（双保险）：会话 JSONL 出现 compact* 条目，或 input 在
  ≥80%×300k=240k 后较上轮骤降 >50%。命中后**补跑一轮**度量恢复表现。
- 止步：压缩+1 轮 / 97% 窗口未压缩 / `--max-turns`（默认 200）/ 连续 3 轮
  pi 失败。

    python3 run_pi_dual_compaction.py --label dual-pi-compact \
        --out results/pi-dual-compact
    # 单 agent 对照（可选）：--agents 1 --label solo-pi-compact

预计用时：~135-150 轮/agent 到压缩，每轮 ~8-20s（cache 命中 TTFT 低，
decode 数百 token 占大头）⇒ **~30-70 分钟**。pi 不暴露 TTFT，精确 TTFT
以 Leg A 为准；Leg B 回答"真实 agent 压缩时会发生什么、恢复多快"。

## 判读要点（对比旧基线）

- v1 基线（KV 6G/350k/旧 119.6G）：sibling p50 1.84s、前缀保留 94%。
  v2 双增长下预期 TTFT 抬升（两阶梯共享 prefill 带宽），关注：
  1. 双 vs 单的 TTFT p50/max 比值（并发干扰系数）；
  2. cached_tokens 保留率是否仍 >90%（两条阶梯互不踩踏前缀）；
  3. MNBT 4096（上游参数）下 176k 大 prefill 瞬态是否复现（固件 +2G
     后的余量验证）；
  4. Leg B：压缩触发点（token 数）、压缩轮 wall、压缩后首轮恢复。
- 产物统一存 `results/<label>/`，跑完把 summary 并入 working doc 对比表。

## 已知边界

- KV 池 8G ≈ 995,876 tokens：2×500k 合成阶梯会**轻微超池**（仅作可选
  压力观察，不算失败）；2×400k 与 2×300k（pi）均在池内。
- pi 压缩是客户端行为（按 contextWindow 300000）：若日后把服务端
  max_model_len 与 pi contextWindow 同步上调（500k），需重估 KV 池
  （2×500k 超 996k 池 ⇒ 双会话满窗会互相驱逐，届时再评）。
