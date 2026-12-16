# capturesizes 生产完整 benchmark（经 nasubuntu portal，2026-09-27 16:46–17:05 +0800）

路径：bench(nasubuntu) → edge nginx :80 → litellm → gb10:8890（capturesizes 生产 boot）。
9 腿 ×3 runs；鉴权 OPENAI_API_KEY（workspace .env）；模型别名 deepseek-v4-flash-0731。
SpendLogs 已入库：76 行 / 28,226 completion tokens（窗口 08:45–09:10Z）。

| 腿 | 聚合 tok/s（3 runs） | TTFT |
|---|---|---|
| decode struct c1 | 59.0 | 0.27s |
| decode prose c1 | 34.3 | 0.29s |
| cc1 struct | 53.5 / 58.0 / 57.2 | 0.28s |
| cc2 struct | 73.0 / 83.9 / 71.3 | 0.45s |
| **cc3 struct** | **101.8 / 102.9 / 95.9** | 0.66s |
| **cc4 struct** | **115.3 / 120.1 / 120.4** | 0.73s |
| cc2 prose | 47.2 / 47.4 / 51.3 | 0.44s |
| cc4 prose | 65.3 / 67.4 / 66.0 | 0.69s |
| **cc4 think-on** | **118.8 / 121.4 / 127.0** | 2.2s |

| prefill 冷阶梯（盐化冷 prompt ×2） | tok/s（rep1/rep2） | TTFT 端到端 |
|---|---|---|
| 8k | 736 / 1,405 | 11.4s / 6.8s（首跑含热身） |
| 16k | 1,753 / 1,723 | 10.9s / 9.8s |
| 32k | 1,421 / 1,818 | 25.7s / 17.5s |
| 64k | 1,720 / 1,542 | 45.4s / 47.6s |
| 128k | 1,792 / 1,798 | 82.1s / 76.6s |

持续冷 prefill ≈ 1.7–1.8k tok/s（128k 双跑最稳），与本地直连口径（1.75–1.97k）一致
——portal 路径对 prefill 无损失。

- 服务端 spec（窗口差分）：accepted 20,181 / drafted 24,303 = 接受率 83%。
- 结构化并发曲线 c1→c4：57 → 76 → 100 → 119（近线性，b=3 修复在 portal 路径同样成立）。
- cc4-prose 65–67：原"4 并发不超 60"的投诉口径，现经完整生产路径稳定超过 60。
- cc4-think 119–127 vs 9/25 B3 采纳腿 66.7（+78~91%）：混合 capturesizes 收益 +
  max_tokens 800（更长窗口让 adaptive-k 收敛 + 摊薄启动）+ portal 流式中继，非单一归因。
- 脚本侧改动（nasubuntu /tmp/portalbench 副本）：Bearer 头、/v1/models 健康检查、
  /metrics 容错、think 腿 None 过滤；gb10 原版未动。
