# exactm-regimes 验证 profile（已执行并回退，2026-09-27，见 results/VERDICT-20260926.md）

## 机制（为什么）
`b12x_blockscaled.py::ensure_plan` 在首个 workload 声明 exact-M 集合后永不替换；
启动 warmup 只按均匀 k 声明 M∈{6,12,18,24}。adaptive-k + per-batch 表生效后，
运行期出现 M=3,5,9,10,20 → 全部回落到慢的 capacity regime（09-25 B3 boot 658 条
warning）。这解释 cc3 聚合 78 < c2 91、b=3 步时 147ms vs 带宽模型 122ms。

## 改动（单变量）
- files/b12x_blockscaled.py：声明 exact-M 时并入 range(2,25)
  （= max_num_seqs 4 × (k_max 5 + 1)），_plan_key 存扩展后集合。
- files/launch-cluster.sh：local patch 5 —— .env 的 B12X_EXACTM_PATCH_FILE(_WORKER)
  触发单文件 bind mount（:ro），worker 走与 HF_CACHE_DIR_WORKER 相同的路径替换。
- recipe 与生产 B3 逐字节相同（files/glm-5.3-flash.yaml 为现网副本）。

## 执行（需用户确认窗口）
    bash ~/project/LLM/profiles/20260926T1455-exactm-regimes/active-profile.sh
    # boot ~6min 后
    bash ~/project/LLM/profiles/20260926T1455-exactm-regimes/run-gates.sh

门禁：G1 挂载生效；G3 capacity warning=0；G4 cc3 聚合 ≥88（基线 78，c2 参照 91）；
G2 count-200 accepted_per_step ≥3.0（坏 boot 冒烟线）。全过 → 采纳并把
launch-cluster.sh patch 5 + .env 两键固化为新生产；任一失败 → deactivate.sh
一键回 B3。

## 风险
- plan_regimes 声明 2..24 可能推高 plan workspace（上限 env
  VLLM_B12X_BLOCKSCALED_WORKSPACE_MAX_BYTES=2GB）或拖长 boot：若 boot 失败/
  卡 warmup，直接 deactivate.sh。
- 该 patch 同时是给上游 eugr 的报告素材：通用修法 = 预声明 2..b_max*(k_max+1)。
