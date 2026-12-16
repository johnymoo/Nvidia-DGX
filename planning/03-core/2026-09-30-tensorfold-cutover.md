# 生产切盘：TensorFold GLM-5.3-Flash（2026-09-30）

**当前生产 = jayleaton/glm53-tensorfold-spark（TF）**，2026-09-30 窗口 19:0x CST 起
取代 B12X NVFP4 栈。门户别名不变（deepseek-v4-flash-0731），LiteLLM deployment
f9b2706e → `http://10.78.0.12:8000/v1`（api_key 哑值 sk-tf-local-noauth，TF 无鉴权）。

## 操作命令（gb10 root 侧）

    cd ~/project/glm53-tensorfold-spark
    bash scripts/serve.sh status     # 双容器 + /v1/models + /health
    bash scripts/serve.sh stop       # 停
    bash scripts/serve.sh start      # 起（prepared 权重后 ~35-60s；config/prod.env）
    bash scripts/serve.sh logs       # 尾日志

gb10-2 侧容器 glm53-tf-r1 由 serve.sh 经 ssh 管理，无需手碰。

## 启动正常判据

`serve.sh status`：r0/r1 Up、`"ok": true`、`max_model_len: 1048576`；
worker（gb10-2）MemAvailable ≥15G；冒烟 1+1 / 中文长答正常。

## 回退 B12X（~3 分钟）

    ssh nasubuntu：litellm 管理 API 把 deployment f9b2706e 的 api_base 改回
      http://10.78.0.12:8890/v1（api_key 置空需带任意哑值；详见窗口记录），或直接
      DELETE + POST /model/new（管理 key 在 litellm 容器 env LITELLM_MASTER_KEY）
    gb10：cd ~/project/glm53-tensorfold-spark && bash scripts/serve.sh stop
    gb10：bash ~/glm53-nvfp4-eval/start-nvfp4.sh   # ~2.5min

## 关键配置（config/prod.env 相对上游 prod.env.example 的差异）

- 四项连接：WORKER_SSH=admin@192.168.88.198、HEAD_IP=192.168.192.181、
  NCCL_*=enp1s0f0np0 / rocep1s0f0（上游预设 f1，我们口是 f0）、两台 HF cache 路径
- **MODEL_PATH = Mia-AiLab/GLM-5.3-Flash-EXL3-TR3-4bpw**（base 权重，非上游的
  abliterated neko-legends；9 月评测遗留，两机已有）
- DRAFTER = incoai DFlash2 snapshot **7d74cdd**（上游证据该 revision 最优）
- MEM_GATE_GIB=100（默认 108 卡死循环：worker MemFree 稳定 ~105）
- GLM53_TF_BATCH_RESERVE_GB=6（默认 11 只装出 1 槽；6 → 4 槽齐，与上游自报
  压力底线一致）
- GLM53_TF_SESSION_DISK_GIB=16（盘紧）
- HOST=0.0.0.0（默认 127.0.0.1，portal 需 LAN 访问；**API 无鉴权**，仅办公室 LAN）

## 已知边界

- 内存余量薄：稳态 worker MemAvailable ~17-20G（上游自报压力底线 6-9G 同级）；
  大文件拷贝/镜像操作勿与生产并存（09-29 OOM 教训）
- FP8 latent KV 与 bf16 贪心输出 bit 级分歧（上游 15/20 prompts 前 78 token 内）；
  质量门禁已过（见窗口记录），但不要期待与 B12X 输出逐字节一致
- base TR3 权重是上游未测路径（上游全部数字在 abliterated 权重上）；menu47 尚未
  在 TF 上重跑（B12X 历史带 off 32/47, think 37-38/47）
- API 无 logprobs、n>1 拒绝；thinking 走 `reasoning` 字段（portal 客户端已兼容）

## portal 全套 benchmark 对比（同口径：nasubuntu edge，9 腿 ×3 + 阶梯）

B12X 列 = 2026-09-27 capturesizes 生产套件；TF 列 = 2026-09-30 切盘后套件
（SpendLogs 入库 155 行；以下含 8890 端口迁移前直连复测值）。

| 腿（portal 口径） | B12X NVFP4（09-27） | TF（09-30） | Δ |
|---|---|---|---|
| decode struct c1 | 59.0 | **101.7**（直连 105.9） | +72% |
| decode prose c1 | 34.3 | **52.7**（直连 50.8） | +54% |
| cc1 struct | 53.5-58.0 | **98.2-99.3**（TTFT 0.23s） | +72% |
| cc2 struct | 71.3-83.9 | **164.3-171.4**（TTFT ~0.35s） | ~2.1× |
| cc3 struct | 95.9-102.9 | **163.8-183.0** | +72% |
| cc4 struct | 115.3-120.4 | **177.6-233.6**（TTFT 0.40-0.67s vs 0.73s） | ~1.8× |
| cc2 prose | 47.2-51.3 | **90.3-90.9** | +80% |
| cc4 prose | 65.3-67.4 | **145.1-148.2** | ~2.2× |
| cc4 think-on | 118.8-127.0 | **222.2-224.4**（TTFT 0.88-0.93s vs 2.2s） | +78% |
| prefill 16k / 32k | 1,723-1,753 / 1,421-1,818 | 1,506 / 1,392-1,617 | ≈持平 |
| prefill 128k | 1,792-1,798 | 1,344 | −25% |
| count-200 | 全对+38 词前导 | 全对、无前导、双跑逐字节一致 | 质量项 |
| 上下文 / 重启 | 500k / ~2.5min | 1,048,576 / ~35-60s | — |

注：TF 长 prefill（≥128k）期间 MemAvailable 最低 3.8G（0550 内存补丁未采纳的
已知行为），过夜观察；portal soak 12 并发 12/12 成功；/health 21 请求 0 错误。
- 2026-09-30 兼容层：TF 迁回 :8890（portal/api 与 vLLM 时代同口）；指标适配层 :8891（~/llm-metrics-adapter/，systemd user 服务 llm-metrics-adapter）把 tensorfold_* 映射为 vllm:* 标准名（token 总量/运行排队/success/spec steps），vmagent LLM_METRICS_PORT=8891 永久指向适配层——后续换引擎只改 adapter.py 的 MAP。原始 tensorfold_* 也随 passthrough 落库；KV 占用%/接受率面板的名称对齐待查 vdev 前端查询串后补映射。

## 2026-09-25 b11 对齐升级（上游 W19+W20，5624dfc → b463237，补丁 71→77）

窗口实录：stop → build+ship **3m32s**（xgrammar 0.2.8 + transformers 5.17.0 进镜像）→ preflight 过（含新双 HCA 端口检查）→ start **234s**（新镜像 id 触发重校准 94.8s 属预期）→ 6 slots、canary ok（75 tok/s，5.75 tokens/round）。RoCE all-gather 正常连接未降级；0 Xid；无 OOM/NCCL 错误。

新采纳开关（都有单开关回退，详见 `config/prod.env` 头注释）：
- `GLM53_TF_DEC_EXPERT_LOADS=1`（0580，routed-expert decode 加载路径）+ `CFG=nc,8,1`
- `GLM53_TF_SELECT_SCRATCH=grow`（0550 采纳半：needle 内存谷底 3.4→<1 GiB）
- `GLM53_TF_CPU_PIN=http`（0530，rank0 HTTP 线程到小核）
- `GLM53_TF_GRAMMAR=1`（0610，xgrammar 结构化输出：response_format json_schema/json_object、guided_*、tool_choice required/named 逐 token 强约束；非约束请求走原路径）
- `GLM53_TF_TOOL_FIXES=all`（0620，工具链修复：content:null 历史渲染、工具步 reasoning 保持、tool_choice none/named、未闭合 think 块内调用提取；仅影响带工具请求）
- NCCL 双 HCA：`NCCL_IB_HCA=rocep1s0f0,roceP2p1s0f0` + `NCCL_PASSTHROUGH=1` + 4 channels（我们两台 Up 口为 f0 对；COMM_BACKEND=roce 下收益有限，但 NCCL 内存省 ~1.4G）
- 未采纳（上游同样关闭）：0570 dense size switch、0590 fat2 prefill experts

窗口内验证（直连 :8890，nasubuntu portal-bench 口径）+ 功能套件（/tmp/validate_b11.py）：

| 腿 | b9（基线） | b11 | 判定 |
|---|---|---|---|
| decode struct c1 | 105.9 | **106.6** | 持平 |
| decode prose c1 | 50.8 | **51.7** | 持平 |
| cc4 struct 聚合 | 242-249 | **242-244**（TTFT 0.32s） | 持平 |
| 功能 8 项（json_schema/json_object/无约束不变/工具调用/空 content 回显链/tool_choice none/effort high/vision） | — | **8/8**（vision 假阳性一次：无效测试 PNG 正确 400） | 全过 |

功能套件要点：`json_schema` 输出按 schema 构造合法（thinking 关）；带 `content:null` + reasoning 回显的多步工具链 200 且答案正确无 `None` 污染（D1/D3 修复生效）；`tool_choice:"none"` 不再发调用（D4）；vision 在 transformers 5.17.0 下正常。max 档精度 bench 的 11 题 JSON 缺失预期被 GRAMMAR=1 消除（下次精度重跑验证）。

回退路径（均已留存）：镜像 `docker tag glm53-tensorfold:pre-b11 glm53-tensorfold:dev`（双机），配置 `config/prod.env.pre-b11`；单开关回退见 config 头注释。证据：`execution/llm-profiles/tf-b11-upgrade/`（gb10 `~/project/LLM/profiles/20260925-tf-b11-upgrade/`）。
