# GLM hermes 真实任务验证窗口（2026-09-11 晚，22:00）

Status: scheduled 22:00 CST 2026-09-11（一次性定时任务自动执行）
Purpose: 补测 2026-09-10 窗口缺失的 hermes 真实任务集（GLM 腿 + DS 对照腿）。
前置事实全部见 `2026-09-10-glm53-flash-validation-plan.md` 与
`2026-09-11-glm53-validation-results.md`——权重就位、镜像 `glm53-flash-sm121:local`
已构建、启动 ~9 分钟、安全包络 300k/0.84、DS 停启用官方脚本。

## 窗口流程（预计 40–95 分钟）

1. `ssh gb10 'SKIP_SYNTH=1 nohup ~/glm53-eval/bin/window-step.sh up …'`
   - 跳过合成 bench；停 DS（官方脚本）→ 起 GLM → 直接跑 hermes GLM 腿
     （x570 `~/glm53-hermes/run-hermes-real-tasks.sh --treatment glm`，
     3 个任务打 `http://192.168.88.181:18888/v1`）
   - boot 失败 → 按既定策略留在现场重试（DS 保持停机），参考
     `window-step.sh status`；常见失败已记录在 09-11 结果文档
2. `ssh gb10 '~/glm53-eval/bin/window-step.sh restore'`
   - 停 GLM → 官方脚本恢复 DS（health + 冒烟 1+1=2）→ 自动跑 hermes DS 腿
     （打 `http://192.168.88.181:8890/v1`，对生产 DS 顺序 3 任务，轻负载）
3. 收证据：x570 `~/.hermes/benchmarks/real-tasks-glm/<RUN_ID>/`（summary.json、
   report.md、每任务 run.json/output）→ rsync 到工作区
   `execution/glm53-eval/results/hermes-<RUN_ID>/`；GLM 侧结果目录同步到工作区
4. 更新 `2026-09-11-glm53-validation-results.md` 的 hermes 小节（对比表：
   每任务 wall / success / agent API calls / input+cache_read+output tokens /
   服务端 decode TPS / prefill TPS / cache hit）
5. git 提交（隐私过滤器对长小数误报 → 对 JSON 数值做 4 位小数截断后再 add，
   处理方式同 09-10 提交）

## 判读要点

- GLM 腿 success 3/3 且无工具调用退化（对比 hermes 在 DS 上的行为）
- 服务端 decode TPS（vllm 口径）vs 09-10 合成数字的偏离
- GLM thinking(low) 在 agent 多轮任务上的输出 token 膨胀（vs DS）
- 任一任务 wall 显著劣化 → 查 output.txt 是否推理循环（vision-exp 的老毛病）
- **唯一可接受终态：DS healthy + 冒烟通过**（hermes 腿失败只记录，不阻塞恢复）
