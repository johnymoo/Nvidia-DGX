# exl3-kv-unlock 验证 profile（2026-09-27，已授权窗口，两腿单变量）

目标：500k 上下文下 KV 池从 631k（1.26×，9/25 retention 窗口实测）向 ~2× 解锁。
- leg A：pin 14G→15.5G、util 0.885→0.90（+2G 显存的直接兑现；0.89 OOM 教训是
  119G 时代，121.6G 下 0.90 绝对占用 ≈ 旧 0.876）
- leg B：pin 17.5G（按 leg A 容量日志校准 24KB/tok）+ util 0.90 + MNBT 7168→2048
  （kit 注释指认的 KV/吞吐权衡位；代价 prefill）
判定：池 ≥1.05M=2.0× 达标；0.88–1.05M 部分达成；accept/step ≥5.5 不回退；
host MemAvailable ≥2G。窗口结束恢复 NVFP4 生产（capturesizes profile）。
