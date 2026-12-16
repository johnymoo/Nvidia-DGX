# nvfp4-capturesizes 验证 profile（已执行并采纳为生产，2026-09-27，见 results/VERDICT-20260927.md）

单变量：recipe command 加 `--cudagraph-capture-sizes "[1,2,3,4,5,6,8,9,10,12,16,20,24,32,40,48]"`。
依据：现 boot 捕获表 [1,2,4,6,8,16,24,32,40,48] 缺老 boot 有的 12 和 adaptive-k 实际
M=3,5,9,10,20（§11）；这些步走 padding 回放（M=9 用 16 图空转 78%）或 piecewise。
exactm 窗口已排除 capacity-regime 假说，这是 b=3 步时 147-156ms 的最后可测嫌疑。

门禁：G1 捕获表含 6 个新档；G4 cc3 median ≥85（基线 74-78）；G2 accept ≥3.0/步；
G5 b=3 步时（人工判读 ≤140ms）。
- 若 vLLM 拒绝该 CLI 格式 → boot 秒败，改 JSON 无引号格式重试。
- 采纳 = recipe 留存（同步 workspace + runbook + 台账）；拒绝 = 重激活
  20260925T1511-b3-adaptive-k（其 files 里是原 recipe）。
