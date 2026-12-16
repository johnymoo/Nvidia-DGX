# VERDICT-20261001: TensorFold 整栈切换（TF-cutover）

决定：**采纳 TensorFold 栈为 gb10/gb10-2 生产**（2026-09-30 切盘，10-01 定档），
B12X NVFP4 栈降级为回退路径（`~/glm53-nvfp4-eval/start-nvfp4.sh`，~3min 回切）。

## 门禁与证据（全部通过）

- 性能（portal 同口径，09-27 B12X 套件 vs 09-30 TF 套件）：
  decode struct c1 59→101.7（+72%）、prose 34.3→52.7、cc4 struct 115-127→177-234
  （TTFT 0.73→0.31s）、prefill 16k/32k 持平、128k −25%；soak 12/12。
- 精度（max 满档公平对比，report-tf.md）：开放题 8.84 **反超官方 8.81**（B12X 8.3）；
  GSM8K 73 vs B12X 80（max 批量 JSON 格式依从下降 + EXL3 4bit 权重差）；CMMLU 68 vs 72。
  high 档：GSM8K 76/CMMLU 72 与 B12X 几乎持平。
- 稳定性：监控全链路上线（适配层 :8891）；OOM 一次（09-29 rsync+构建与生产并存，
  教训=重主机操作错峰）。

## 最终配置（config/prod.env，2026-10-01 定稿）

- 引擎参数（相对上游 prod.env.example）：MEM_GATE_GIB=100、
  GLM53_TF_BATCH_RESERVE_GB=6、GLM53_TF_SESSION_DISK_GIB=16、HOST=0.0.0.0、
  NCCL_*=f0 口、MAX_TOKENS=**131072**（原 32768 会切长思考）
- 档位：**BATCH=6 生产**（C6 实测 struct 峰值 283/prose 170 为吞吐峰值点；
  C8 饱和无增益且每流变慢；C4 保守档）。profile 文件：prod-batch6.env /
  prod-batch8.env（切档 = cp + stop/start，~35s）
- effort 语义：4 档（none/minimal=off、low、medium→high、high、max），
  默认 **high**（GLM53_TF_DEFAULT_EFFORT）；max 需请求显式携带
  （ZCode: provider 模型选 deepseek-v4-flash-0731$max）。
  **high=格式稳+快（批量任务），max=开放题质量反超官方但慢 ~4×**
- 权重：base TR3-4bpw EXL3（Mia-AiLab 镜像）+ DFlash2 7d74cdd；非上游实测的
  abliterated 路径，精度门禁自证
- 兼容层：API :8890 不变；指标适配层 ~/llm-metrics-adapter/:8891（vllm:* 契约，
  llamacpp 间隔 gauge + request-log 推导 spec/kv 系列已入 LLM-Portal PR #143）

## 回退

两台 compose down（tf+mentatd 不动）→ `bash ~/glm53-nvfp4-eval/start-nvfp4.sh`；
LiteLLM deployment api_base 切回 10.78.0.12:8890（B12X 同口）。

## 探索过程（详见 planning/02-working/ 09-29/09-30/10-01 各记录）

max 两轮踩坑：32k 帽切断长思考（72 补答/9 缺失）→ MAX_TOKENS 131072 重跑；
max 批量 JSON 依从性差是模型行为非引擎缺陷。活动面板语义=60s 窗口峰值
（适配层 v3）；5s 抓取（原 15s 短爆发不可见）。

## 2026-10-02 复核：一键切换可用性（v0.6.0 生产上线后）

- **零编译零下载验证通过**：从 tf060 栈切到本 profile，引擎 42s 就绪（"ready after 42 s"，
  canary 78.8 tok/s），内核缓存（顶层 `~/.cache/tensorfold-glm53/{torch_extensions,triton}`）
  与 v0.6.0 栈（`ae8d1c789b47/` 按镜像哈希子目录）互不覆盖，无任何编译/下载。
- **内存门禁坑已固化修复**：MEM_GATE_GIB=100 要求 worker MemFree ≥100G；v0.6.0 栈停掉后
  worker 仍有 ~22G page cache（prepared/HF 读取残留），无免密 sudo 的 drop_caches 被拒 →
  serve.sh 卡门禁循环（当天实测整段 452s，其中 ~370s 是这个循环）。修复 = worker 放
  `~/.local/bin/fadvise-free.py`（posix_fadvise DONTNEED，不需 root，96→115G 实证），
  active-profile.sh 在 serve.sh start 前调用（已加，含 .pre-fadvise 备份）。
  修复后预期一键切换 = 停 v06（~10s）+ fadvise（~5s）+ serve.sh start（~60-90s）+ 校验。
- 权重/drafter 均有 x570 冷备（见 `planning/02-working/2026-10-02-tf060-upgrade-prep.md` 同步记录）。
