# GLM-5.3-Flash-NVFP4 双 GB10 部署 runbook（2026-09-23 定稿）

状态：**生产运行中**。本文件是该栈的权威操作手册（start/stop/status/rollback/
recovery），配置与权重已全部固定。详细证据链见
`planning/02-working/2026-09-20-spark-vllm-docker-b12x-nvfp4.md`。

## 一、固定不变的要素

| 要素 | 值 | 固定方式 |
|---|---|---|
| 模型 | local-inference-lab/GLM-5.3-Flash-NVFP4-Spark | revision **a608241037e4c2565356bff7ca293f2133888f88**（recipe 内 `model_revision` + 命令行 `--revision`，离线缓存 refs/main 一致） |
| 对外名 | `GLM-5.3-Flash-EXL3`（portal/客户端无感） | recipe `--served-model-name` |
| 栈 | eugr/spark-vllm-docker B12X（镜像 `eugr/spark-vllm-b12x`，digest pin） | launch-cluster.sh RepoDigest 校验 |
| 参数（=上游原值） | KV **8G pinned = 1,061,538 tok（2.12x @500k）**、max_model_len **500k**、MNBT **4096**、util 0.87、MTP k=5、block 256、seqs 4 | recipe（workspace 副本 `execution/nvfp4-deploy/glm-5.3-flash.yaml`） |
| 本地补丁（4 个，均为有意偏离上游） | ①`--served-model-name` ②`--enable-prompt-tokens-details` ③`--revision` 接线 ④`HF_CACHE_DIR_WORKER` worker 挂载覆盖（launch-cluster.sh，备份 .orig/.orig3） | gb10:~/glm53-nvfp4-eval/spark-vllm-docker/ |
| 权重（46 safetensors / 175G / sha256 已验） | head `~/models/hf-nvfp4`、worker `~/models/hf-nvfp4`（admin）、**备份 x570 `:/mnt/LLM/glm-nvfp4/`** | start 脚本启动前自动校验 shard 数 + refs/main |
| 网络 | TP=2 over CX7 RoCE：`enp1s0f0np0`，roce twins，GID 3，head 192.168.192.181 / worker .198 | .env |
| 固件 | xFusion BIOS 01.53.05.01 + EC 3.5.11 + USB-C PD 5.22（121.6G，capsule 存档 `~/fw-xfusion-20260921/`） | 2026-09-21 升级并验证 |

## 二、操作命令（gb10 上执行）

    # 启动（幂等：自动停旧容器、校验权重与 revision，再拉起）
    bash ~/glm53-nvfp4-eval/start-nvfp4.sh
    # 状态（API/容器/KV 池线/两台内存）
    bash ~/glm53-nvfp4-eval/status-nvfp4.sh
    # 停止
    bash ~/glm53-nvfp4-eval/stop-nvfp4.sh

启动正常判据：日志 `/tmp/nvfp4-serve.log` 出现 `Application startup complete`
且 `GPU KV cache size: 1,061,538 tokens`（约 2.5 分钟，权重热缓存时）。

已知瞬态：若启动报 `RoCE proxy failed: RDMA write to rank 1 failed:
transport retry counter exceeded (vendor_err 0x81)`，**先查链路**
（两台 `ip -br link show enp1s0f0np0` + `rdma link show` 应 UP/ACTIVE、
互 ping 通）——链路健康时属 rank1 proxy 就绪竞态，**直接重跑 start 即可**
（2026-09-23 实证一次重试成功）。

## 三、回滚

- **回退参数**（如需回到 6G/350k 窗口配置）：改 recipe 三行
  （kv_cache_memory_bytes 6G / max_num_batched_tokens 2048 /
  max_model_len 350000）后 `stop && start`；历史证据在 working doc。
- **回退整个 B12X 栈到旧 GLM-EXL3**：
  `docker start glm53-exl3-head`（gb10）+ `docker start glm53-exl3-worker`
  （gb10-2），再 `docker stop vllm_node` 两台。EXL3 容器与权重仍在原位。
- **权重恢复**（若任一节点损坏）：从 x570 拉
  `rsync -a --no-group x570:/mnt/LLM/glm-nvfp4/ ~/models/hf-nvfp4/`
  （gb10 已有 x570 公钥授权；worker 用 `~/x570-move.sh` 同通道）。
  恢复后 `refs/main` 若缺失：写入 `a608241…` 一行。

## 四、验收基线（2026-09-21 窗口实测，回归时对照）

KV 1,061,538 tok / 2.12x @500k；双 agent 400k 阶梯 TTFT p50 3.06s / max
8.5s / 前缀保留 99%；hermes 3/3 墙钟 230s；冷 prefill 1,827–2,018 tok/s
（16k–492k）；vision on 6/6；menu47 off 47/on 39。
已知待解：structured decode 33 vs EXL3 77（acceptance 回归，MNBT A/B 待做）。

## 五、脚本与配置的版本控制

canonical 副本在 workspace：`execution/nvfp4-deploy/`（recipe + 三脚本）。
gb10 上 spark-vllm-docker 为活体克隆（含 4 个本地补丁）；重装/换机时以
workspace 副本 + 本文为准重建。cron 兜底/固件 capsule 等周边证据见 working doc。

## 六、崩溃条件确认（2026-09-24 根因闭环）

### 6.1 重启竞态崩溃（09-23 15:57 UTC 实证）

现象：`b12x preparation failed: RoCE proxy failed: RDMA write to rank 1
failed: transport retry counter exceeded (vendor_err 0x81)`。

根因链（head dockerd journal 铁证）：
1. **vLLM 不响应 SIGTERM**——journal 三次记录 "Container failed to exit
   within 10s of signal 15 - using the force"，每次 `docker stop` 都以
   SIGKILL 收场（89G mmap + 活跃 RoCE QP 的进程无法优雅退出）。
2. SIGKILL 后内核/ mlx5 需要**数秒到数十秒**拆 QP、注销 ~90G 内存注册。
3. start 脚本 stop→launch 背靠背：新容器 join 25-45s 后，rank0 先到 RoCE
   prep 阶段向 rank1 发 RDMA write，此刻 rank1 新引擎的 QP 尚未就绪
   （前驱进程拆解与新引擎初始化争抢设备）→ 固定重试预算（秒级）耗尽 →
   整个引擎硬失败。
4. 直接重跑即成功：前驱变成短命失败容器（秒拆），rank1 及时就绪。
   历史手工操作 stop/start 间隔总在分钟以上，所以从没踩过——是 start
   脚本自动化把背靠背时序暴露出来了。

**加固（已入 start.sh，未重启生效）**：stop 后轮询两台 `pgrep -f VLLM::`
直至全部消失（最长 90s）+ 3s 缓冲再拉起。

### 6.2 OOM/内存类故障条件表（09-20/21 级联 + 本窗口证据）

| 条件 | 故障模式 | 实证 |
|---|---|---|
| KV pin > 余量（weights ~87.5G + workspace ~2G + OS ~5G 之后） | boot 期 NVRM 全局 OOM | 09-20：KV 16G/12G 在 119.6G 上必死 |
| max_model_len 最坏单请求校验不过 | 启动直接 ValueError | 09-20：500k 需 3.76G > 池内 3.13G；+2G 固件后过 |
| MemAvailable < ~1G 时大冷 prefill | NVRM NV_ERR_NO_MEMORY 瞬态（杀请求不杀引擎） | 09-20：176k@MNBT4096 瞬态失败一次；09-21：350k 在 168MB 地板全过（边缘但可过） |
| 稳态执行 drop_caches | 干净权重页被逐 → mmap 重读抖动 → prefill 崩到 54.6 tok/s | 09-21 memguard 事件；**boot-only 使用** |
| MemAvailable 触底 + 用户进程竞争 | 内核 OOM-killer 杀无辜进程 | 09-21：pipewire 被 OOM 杀（dmesg） |
| 基准期低谷 250-320MB（vs 稳态 1.5G/3.5G） | 大冷 prefill/churn 期贴边 | 09-21 阶梯 mem_min 166-254MB 全过；余量不足时优先降 KV 而非冒险 |

判定口诀：**启动失败先看 KV pin 与校验行；运行期 NVRM 瞬态看 MemAvailable
是否 <1G；性能突然塌方查是否有人 drop_caches；无辜进程被杀看 OOM killer。**
