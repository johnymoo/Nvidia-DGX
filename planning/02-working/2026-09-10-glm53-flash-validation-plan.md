# GLM-5.3-Flash-EXL3 验证窗口计划（2026-09-10 夜间）

Status: **completed** — 结果见 `2026-09-11-glm53-validation-results.md`。
执行策略在窗口中按用户指示调整：DS 保持停机反复重试 GLM（共 5 次启动尝试），
benchmark 全部完成后才恢复 DS。目标已全部达成。
Goal: 在今晚空闲窗口内部署 GLM-5.3-Flash-EXL3（2×GB10，MiaAI-Lab 配方），跑完
benchmark 评估，然后**恢复 DeepSeek-V4-Flash-Vision-Exp 生产**。窗口结束的唯一
可接受终态是 DS 服务恢复健康。

对照仓库（已 clone 到 `planning/01-raw/GLM-5.3-Flash-EXL3-2x-DGX-Sparks`，
研究前先 `git pull`）：README 声称 E3 grouped fat-expert prefill ~1,430–1,640
tok/s（8k–256k）、structured decode 62.9 tok/s @c1（DFlash2 k=7）、prose 27–32
tok/s @c1、850k ctx。本窗口用独立实测验证这些数字在本 kit 上是否成立，并回答：
值不值得替换现网 `deepseek-v4-flash-vision-exp`。

## 窗口内服务影响（已确认）

- 停 DS（head :8890 + worker rank）预计 ~2.5–3.5h。tradingagents-ashare 走
  `:8004` qwen 代理（已核实其 env `TA_BASE_URL`），不受影响；qwen proxy 不受影响。
- **DS 停止/恢复必须用部署自带脚本**（23:48 首次尝试用裸
  `docker compose -f <abs-path> stop` 因 CWD 不对、compose 读不到项目
  `.env.dspark` 而 no-op，被编排器安全门拦下并自动恢复，生产无损）：
  - 停：`/home/chriswang/dspark-vision/stop-deepseek-v4-flash-dspark.sh`
    （worker 先、head 后；实测 ~10s 完成，容器保留）
  - 起：`/home/chriswang/dspark-vision/start-deepseek-v4-flash-dspark.sh`
    （自带健康等待，最长 ~25 min）
  - 停 DS 后 host MemAvailable 从 ~5 GB 回到 ~117 GB（UMA 释放实测）。
- GLM API 只在窗口内存在于 head `:18888`（`:8888` 被 host 上的 local-portal
  端口注册服务占用，不可用）。

## Kit 配置（与仓库默认的差异及理由）

| 项 | 值 | 理由 |
|---|---|---|
| HEAD_IP / WORKER_IP | 192.168.192.181 / .198 | CX7 fabric 直连（DS NCCL 同款链路） |
| CX7 接口/HCA | enp1s0f0np0 / rocep1s0f0（两台同） | 本 kit 活动口是 f0，不是仓库 kit 的 head f1 |
| NCCL_IB_GID_INDEX | 3（两台同） | 两台 GID3 = RoCE v2 + 自身 fabric IP（已验证） |
| PORT | 18888 | 8888 被占 |
| MAX_MODEL_LEN | 500000 | 两台 host 内存薄（共租服务，119G 仅 ~5G available）；500k+0.84 是维护者实测可稳定 boot 的配对，且覆盖 256k 评测阶梯 |
| GPU_MEM_UTIL | 0.84 | 同上；0.85+ 时长 prefill 有 host OOM 崩 head 前科（仓库 2026-09-06） |
| 其余 | 仓库默认（E3 grouped on、DFlash2 k=7、MNBT 7168、seqs 4、rightsize、ablitz off、adaptive-k/dense-fp8 off） | 对齐 README 收据口径；provisional 优化不参与本轮 |
| IMAGE | glm53-flash-sm121:local（head 本地构建） | GHCR `:exl3` 早于 E2/E3；stamp 漂移时 start.sh 会重建 |

权重：head 缓存快照 `024db9f7`（refs/main，120 shards 完整）+ DFlash2
`dc77ff1c`；两台均已就位（worker 上已有一份完整拷贝，rsync 零传输）。

## 窗口流程（run-glm53-window.sh，跑在 head，nohup）

0. 前置：prep verify.ok + pull.ok 存在；记录 DS 当前健康状态作证据。
1. 等 DS 空闲：poll `:8890/metrics` `vllm:num_requests_running`==0（≤30 min）。
2. 停 DS：head 先、worker 后（compose stop）；验证 :8890 拒绝连接。
3. 构建 E3 镜像（DS 停止后才能编译——现在 host 只剩 5G available，nvcc 有 OOM
   误杀生产 rank 的风险）。构建失败→回退 GHCR `:exl3` 并改 env
   `EXL3_FAT_GROUPED=0 EXL3_FAT_KERNEL=0`（旧镜像无 E2/E3 内核，prefill 慢
   ~40% 但可评），结果里记 fallback_mode。
4. `SKIP_PULL=1 SKIP_DOWNLOAD=1 SKIP_SYNC=1 ./start.sh` 起集群
   （worker rank1 headless + head API）；健康等待 ≤60 min；记录 KV pool 行。
5. 评测（每项失败继续下一项；服务器死→进回滚）：
   a. coherence 冒烟（repo bench_decode，含 Paris/9.9/NaN 检查）
   b. decode：structured ×5、prose ×5（repo 口径：temp 0、thinking off、400 tok）
   c. 并发 decode：c2/c4 structured ×3、c2 prose ×3（聚合 + 每流）
   d. prefill 阶梯 8k/16k/32k/64k/128k/256k ×2（唯一 salt 冷 prompt，
      TTFT 客户端测；全程采样 MemAvailable，<1.2 GiB 即熔断剩余阶梯）
   e. vision 套件（vision_compare.py 注入 glm 服务）：6 个合成视觉题 +
      周菜单生产任务（week36-menu.png，47 项判分，off 模式必跑，low-thinking
      模式跑一次）+ 1024×768 流式 c1×3/c2×2 × 两模式
   f. 采集 boot 用时、KV pool、head/worker 日志、free -g
6. 停 GLM（`./start.sh stop`），确认两容器移除。
7. 恢复 DS：worker compose start → head compose start → poll :8890/health
   ≤20 min → /v1/models 校验 `deepseek-v4-flash-0731` → 冒烟对话。
8. 汇总 `summary.json` + state 标记；结果目录拷回工作区。

## 回滚门（任一触发→立即恢复 DS）

- GLM 健康 60 min 未就绪，或任一容器启动后退出；
- bench 中途 /health 失去响应；
- head MemAvailable < 1 GiB（prefill 熔断后仍异常）；
- 恢复 DS 20 min 未 healthy → state=restore_failed（人工介入，compose 日志留证）。

## 验收门（结果判读，区分"速度证据"与"切换决策"）

速度证据（对照 DS 实测：c1 ~38–50 tok/s 散文 / 43–55 结构化；prefill 旧栈
1.6–1.8K tok/s；TTFT 64%≤0.5s；1M ctx、细粒度 prefix 83% 命中）：
- prefill 阶梯是否复现 README 的 ~1.5K 平台期（E3 生效 = 与 E2 收据 ~1.1K 拉开）；
- structured/prose c1 与 c2/c4 聚合；
- 256k 冷 prefill 完成 + 内存曲线安全。

切换决策主要看质量（速度上 GLM 只在结构化内容有优势，散文反而慢）：
- 菜单任务 GLM off 得分 vs DS 9/47、Qwen3.8 45/47（≥40 强候选；25–39 部分；
  <25 无改善）；low-thinking 是否同样劣化；
- 6 个合成视觉题是否 6/6；grounded 前缀是否正常；
- XGrammar/structured output + vision + speculative 组合是否稳定（无 rank 崩）。

许可约束（结论必须携带）：DFlash2 = CC BY-NC-ND 4.0（仅研究/评测），脚本
AGPL-3.0——若转生产需换 MTP k=2（decode ~25 tok/s，优势消失）或取得许可。

## 证据位置

- 窗口原始日志/JSON：head `~/glm53-eval/results/<ts>/`，窗口结束后镜像到
  工作区 `execution/glm53-eval/results/<ts>/`。
- 结果文档：`planning/02-working/2026-09-10-glm53-validation-results.md`（窗口后写）。
- 复用脚本：`execution/glm53-eval/`（glm53.env、prep_remote.sh、
  bench_prefill_ladder.py、bench_concurrent.py、vision_glm_runner.py、
  run-glm53-window.sh）。
