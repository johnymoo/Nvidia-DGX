# eugr/spark-vllm-docker（B12X + NVFP4 技术栈）研究

日期：2026-09-20（来源：github.com/eugr/spark-vllm-docker README + `recipes/glm-5.3-flash.yaml` + `recipes/deepseek-v4-flash-0731.yaml`，经 web_reader 抓取；gb10 侧代理 192.168.88.2:7890 与 GitHub 直连当时均 000 不通，raw 文件未能在主机侧落盘）

## 是什么

双 DGX Spark 上跑 vLLM 的 Docker 工具集（`serve.py` 启动器 + sparkbridge 网络调优容器 + sparkmetrics）。
与我们 MiaAI-Lab kit 的本质区别：它用 **B12X 栈** —— `ghcr.io/luke-alonso/b12x-vllm:v0.10.1.2-rc2`
（Luke Alonso 的 sm12x 优化 vLLM fork，CUTE_DSL_ARCH=sm_121a 自定义 attention/moe/linear 内核，
AOT 编译，kernel cache 走 GHCR OCI artifacts），而非 MiaAI fork（DFlash2 投机解码 + EXL3 kernel）。

集群模式：head 一个 API server + ray worker（`--cluster`）；sparkbridge 做 ip_forward/ipv6_ufo/tcirtmtu；
NCCL 走 RDMA（与我们 CX7 GID 3 的做法同类）；`--nccl rdma` 健康检查。

## GLM-5.3-Flash recipe（2026-09-04 增，09-06 改 B12X loader + KV 钉 8G）

关键参数（cluster-only，TP=2 DCP=1）：

| 参数 | eugr NVFP4 | 我们 GLM EXL3（B' 当前） |
|---|---|---|
| 权重 | `local-inference-lab/GLM-5.3-Flash-NVFP4-Spark`（modelopt_mixed） | `Mia-AiLab/GLM-5.3-Flash-EXL3-TR3-4bpw` |
| 内核 | b12x attention/moe/linear | EXL3 kernel + MOE_FAST |
| 投机解码 | MTP k=5 | DFlash2 k=7（实测 accept 6.86/step，structured 98%） |
| max_model_len | **500,000**（recipe 原文；README 行文里的 "1M" 为上游宣传口径） | 450,000 |
| MNBT | 4096 | 7168 |
| block_size | 256 | 3584（prefix-cache 对齐口径完全不同） |
| KV | `kv_cache_memory_bytes: 8G`（手动钉） | gpu_mem_util 0.88 自动画像 |
| max_num_seqs | 4 | 4 |
| gpu_util | 0.87 | 0.88 |
| 其他 | VLLM_ENABLE_ROCE_ALLREDUCE=1 + proxy max 2MB；INSTANTTENSOR_BUFFERED；B12X_POLICY_MODE=auto | — |

## 数据对比（同代硬件：双 GB10；宣称 vs 我们实测）

| 指标 | eugr NVFP4 GLM（README 宣称） | 我们 GLM EXL3（20260919T165900Z 实测） | 我们 DS4.1-Flash EXL3（20260917T152417Z 实测） |
|---|---|---|---|
| 冷 prefill | 1600–2000 tok/s | 1243–1366（ladder 8k–256k 全程平坦） | 8k 915 / 16k 631；**32k 起中止**（宿主 MemAvailable 最低 795MB 触发保护） |
| decode b1 | ~90 tok/s | prose 31.5 / structured 72.4 | prose 31.3 / structured 41.9（dspark k=3，accept 2.08） |
| 并发 c4 structured（aggregate/stream） | 未公开 | 179.9 / 46.8 | 60.3 / 15.4 |
| 质量 | 未公开 menu/agent 数据 | menu 39/47 | menu 38/47；vision 6/6 |

B12X fork 自家 bench（DS 系模型）：prefill ~1630 / decode ~87 tok/s。

## 结论与可行动点

1. **prefill 差距是实打实的方向**：宣称 1600–2000 vs 我们 ~1300。若本地复现，160k 冷 prefill 从
   ~130–160 s 降到 ~95–110 s（缓解但不消除 admission-evict 悬崖——那是调度行为，与内核无关）。
2. **decode ~90 tok/s 若可比是 2–3×**，但宣称口径不明（上下文长度/任务类型/量化质量均未给），
   只能当假设，需本地 A/B。
3. **代价是整栈替换**：不同量化 checkpoint（NVFP4 质量未验证 vs EXL3 4bpw 已过 menu/vision/agent 套件）、
   不同 fork（rc 版本）、block 256 vs 3584 的 prefix-cache 行为差异、无 DFlash2、无 APC retention。
   权重体积量级相同（NVFP4 ≈ EXL3 4bpw ≈ 4.x bit/effective weight），省的不是权重而是激活/loader 开销。
4. **可单独借鉴**：`VLLM_ENABLE_ROCE_ALLREDUCE=1` + NCCL proxy 2MB 上限（CX7 小 allreduce 卸载）；
   KV 手动钉小的思路（我们 DS41 早已这么干）；1M context + MNBT 4096 的组合说明其激活足迹远小于我们。
5. **阻塞项**：LAN 代理 2026-09-20 从 gb10 不可达（curl 000，直连 GitHub 也不通），
   下载 ~100+GB NVFP4 权重当前无法进行；恢复代理是任何 B12X 试验的前置。

## 顺带核实：DS4.1-Flash-EXL3 的 KV cache 比（9/17 窗口）

- boot 行：`GPU KV cache size: 597,614 tokens, Maximum concurrency for 300,000 tokens per request: 1.99x`
  → **KV 比 1.99x @ 300k**，且是用 `kv_cache_memory_bytes=2147483648`（每 rank 仅钉 2 GiB，fp8_ds_mla）
  达成的——MLA 每 token KV 极小，与 GLM hybrid（mamba+MLA+SWA，pool ~12 GiB 级）是数量级差异。
- 同口径对照：GLM EXL3 9/19 首窗（300k）≈1.16x（kv-capacity-log 438/378 块）；方案 B（MNBT 2048）
  2.64x（1,189,038 tok）；B' 当前（MNBT 7168）**1.51x**（679,285 tok @450k）。
- DS41 短板：并发 aggregate 仅为 GLM 1/3；32k+ 长 prefill 宿主内存崩（EXL3 反量化缓冲 + MNBT 1536），
  ladder 中止。生产首选仍是 DS-V4-Flash-0731（dsh 对照 session TTFT 全程 1.4–2.4 s 稳定）。

## 下一步（未排期）

- 代理恢复后：下载 NVFP4 GLM 权重走代理多连接（aria2c），用同一 benchmark 套件
  （bench_decode/bench_prefill_ladder/bench_concurrent + menu47 + dsh agent 场景）A/B B12X 栈。
- 不换栈的轻量试验：当前 GLM 容器加 `VLLM_ENABLE_ROCE_ALLREDUCE=1` 观察 prefill/decode 变化。

## 2026-09-20 晚间推进（代理恢复后）

**NVFP4 权重实际数据**（HF API 核实）：58 文件 / **174.8 GiB** / 36 个 safetensors shard
（每个 ~4.7 GiB），repo `local-inference-lab/GLM-5.3-Flash-NVFP4-Spark`，**非 gated**。
与 EXL3 TR3-4bpw（164 GiB）体量相当——B12X 的内存优势不在权重大小，在 loader/激活足迹。

**基础设施事实**（gb10 实测）：

- 代理 88.2 恢复（github/hf 经代理均 200）；**ghcr.io 与 Docker Hub 可直连**
  （ghcr /v2/ 返回 401=可达未认证），镜像不需要代理。
- B12X 运行时镜像：**`eugr/spark-vllm-b12x:latest`（Docker Hub 预构建）**；
  `--exp-b12x` 默认拉预构建镜像，本地构建路线是 `local-inference-lab/vllm@dev/karmic-kraken`
  + torch 2.13.0 + cutlass-dsl 4.7.0 + docker/ 下 20 个 patch 脚本（编译小时级，非首选）。
- gb10 装了 aria2 1.37.0（apt，走代理）；NVFP4 权重**已下载完成**（2026-09-21 ~00:50，
  57/57 文件 175G、46 个 safetensors=36 主 shard+MTP/draft 附加权重、零错误、无 .aria2 残留）：
  `~/glm53-nvfp4-eval/model/`，日志 `~/glm53-nvfp4-eval/aria2-nvfp4.log`。全程 ~1.8h（均速 ~27 MB/s）。
- eugr 仓库已克隆到 gb10 `~/glm53-nvfp4-eval/spark-vllm-docker`（launch-cluster.sh 默认
  MEM_LIMIT 110G / shm 64G / 挂 HF cache，ray 集群模式）。

**worker（gb10-2）权重归档到 x570——已完成（2026-09-21 00:28）**：

- 释放结果：worker `/` 从 184G 空闲（90% 用）→ **910G 空闲（48% 用）**，共移出 815 GiB
  （875,739,165,725 字节，5 目录全部字节级校验一致后删源）。
- 保留核验（搬移后 du 确认完好，glm53-exl3-worker 容器全程在役）：
  `models--Mia-AiLab--GLM-5.3-Flash-EXL3-TR3-4bpw`（164G）、
  `models--deepseek-ai--DeepSeek-V4-Flash-Vision-Exp`（157G）、
  `models--incoai--GLM-5.3-Flash-DFlash2`（2.2G draft）。
- 归档端 `x570:/mnt/LLM/gb10-2-archive/MANIFEST.md` 已生成（5 条记录，逐项含原始路径、
  字节数、删除时间、恢复命令 `rsync -a chriswang@192.168.88.75:/mnt/LLM/gb10-2-archive/<name>/ <origin>/`）。
  归档明细：dsv41-flash-exl3 385G / minimax-h3-models 164G / DeepSeek-V4-Flash-0731 155G /
  llama.cpp-cache 89G / unsloth-Qwen3.8-27B-NVFP4 22G。x570 卷 18T→19T 用量（9.5T 空闲）。
- worker 上脚本留存：`~/x570-move.sh`（rsync 主搬移）、`~/x570-verify-delete.sh`（v3 校验删除）、
  日志 `~/x570-move-console.log`。
- 校验门踩坑记录（v1→v3）：v1 用 `du -sb`（含目录 inode，NFS 与 ext4 目录尺寸差 ~3KB → 误报）；
  v2 两侧各自 awk `print`/`%d`（x570 侧 awk 以 `%g` 科学计数法或 INT32_MAX 输出大数 → 误报）；
  **v3 正确做法：远端只跑 find，尺寸列表拉回本地用同一个 awk `printf "%.0f"` 求和比对**。
  所有误报方向都是"源保留"（fail-safe），无数据风险。

**A/B 窗口决策点**（未定，需要用户拍板）：B12X 栈部署需整机替换当前 GLM 服务
（dsh relay 现役 + 外部共享流量会中断）；NVFP4 权重双节点各需 ~175G
（worker 归档后 ~1T 空闲足够；head 652G 足够）；worker 侧权重同步走 CX7
admin@192.168.192.198 fabric 路径。

## 2026-09-21 A/B 实测（用户开窗："现在开始"；agent 阶梯为先决门禁）

**部署过程排障记录**（最终可用配置前的 8 次迭代，全部留痕于 `~/nvfp4-launch.log`）：

1. 镜像 digest 校验失败：head 是 classic overlay2（`.Id`=config digest），worker 是
   containerd snapshotter（`.Id`=manifest digest），`.Id` 跨存储语义不可比。
   补丁 `launch-cluster.sh` 改比 `RepoDigest`（语义更严格，上游 .orig 备份保留）。
2. head :8000 被 `local-portal-gu`（既有服务）占用 → recipe 改 `--port 8890`。
3. 容器直连 huggingface.co 挂起 → `.env` 加 `CONTAINER_HF_HUB_OFFLINE=1`+
   `TRANSFORMERS_OFFLINE=1`（模型/分词器全在本地 hub cache）。
4. worker 权重 FileNotFoundError：launcher 在 head 解析 `HF_HOME=/home/chriswang/...`
   后把**字面路径**传给 worker 的 docker run（worker 无该用户，docker 自动建空目录）。
   解法：双节点 `/tmp/hf-nvfp4/hub/` 共享路径（同盘 rename 零拷贝），
   启动时 `HF_HOME=/tmp/hf-nvfp4`。
5. recipe 的 `kv_cache_memory_bytes` 默认值是死参数（command 模板未引用）→
   模板补 `--kv-cache-memory-bytes {kv_cache_memory_bytes}`。
6. 内存挤压链：KV 16G→全局 OOM（loader 的 80.9G 文件映射页缓存+UMA 双份）；
   KV 12G→仍 OOM；util 0.92→超启动自由内存（106.6G）；最终
   **KV 6G + util 0.88 + max_model_len 350k + MNBT 2048**（原 4096）。
   MNBT 2048 使稳态空闲从 ~1G 恢复到 3-4G，176k+ 高上下文 prefill 的 NVRM
   瞬时分配失败消失。
7. memguard（`~/nvfp4-memguard.sh`，MemAvailable<15G 时 drop_caches）**仅限 boot 期**
   （捕获阶段防全局 OOM）；稳态期必须停——否则每 2s 驱逐 80G 权重页缓存，
   冷 prefill 从 1700 崩到 54.6 tok/s。已验证此污染路径。
8. 踩坑记录：`pkill -f` 匹配含目标串的自身命令行（3 次）；heredoc 里未加 `-n`
   的 ssh 吞掉脚本剩余 stdin。

**最终部署**：`cd ~/glm53-nvfp4-eval/spark-vllm-docker && HF_HOME=/tmp/hf-nvfp4
./run-recipe.sh recipes/glm-5.3-flash.yaml --port 8890 --gpu-memory-utilization 0.88
--max-model-len 350000`；boot ~6 min；KV 池 **746,907 tokens / 2.13x @350k**；
双 rank 容器 `vllm_node`。回滚：`docker start glm53-exl3-head`（head）+
`docker start glm53-exl3-worker`（worker），vllm_node 反向 stop。

**实测数据**（NVFP4 结果 = `execution/glm53-eval/results/nvfp4-20260921b/` +
agentladder-nvfp4/；EXL3 对照 = 20260919T165900Z + 方案 B' benchmark）：

| 指标 | GLM EXL3 B' | B12X NVFP4 | Δ |
|---|---|---|---|
| KV 池 | 679,285 tok / 1.51x@450k | 746,907 tok / **2.13x**@350k | 池 +10% |
| agent solo（→176k）TTFT p50 | 2.5–3.6 s | **1.51 s**（max 6.8） | ~2× |
| **sibling 悬崖场景** | 每步 155–160 s，cached=0 | **p50 1.84 s**，max 66 s（仅首步排队），prefix 命中 94% | **悬崖消失** |
| 冷 prefill 8k/16k/64k/128k/256k | 1303/1366/1336/1310/1243 | **1615/1720/1760/1749/1716** | +25~38% |
| decode structured c1 | 72.4 tok/s（DFlash2 k=7, accept 6.9） | 54.8 tok/s（MTP k=5） | **-24%** |
| decode prose c1 | 31.5 | 29.8 | -5% |
| conc struct c2 / c4（agg） | 115.8 / 179.9 | 88.1 / 133.7 | -24~26% |
| conc prose c2（agg） | 46.8 | 42.2 | -10% |
| vision 质量（thinking off/on） | 5/6 / — | 0/6（空格剥离怪癖）/ **6/6** | on 全过 |
| menu47 | 39/47 | 内容全字段提取（严格 JSON，未算分） | ≈ |

**结论**：

1. **第一关（agent 阶梯）决定性通过**：dsh 杀手——admission-evicts-all 悬崖——在
   B12X/tip 栈上不存在。sibling 100k 大请求 admit 后主 agent 前缀保留 94%、
   TTFT p50 1.84s。这是 EXL3 无法通过的场景。
2. 冷 prefill +25~38%（1700 vs 1300 tok/s 平坦到 256k），TTFT 类负载全面占优。
3. decode 5~26% 慢于 EXL3（MTP k=5 打不过 DFlash2 k=7 的 structured accept）；
   流式长输出的 agent 步骤会付这个代价。dsh 型任务（TTFT 主导）净收益为正。
4. 服务面瑕疵：不回 `cached_tokens` 字段；thinking-off 路径输出空格被剥
   （vision 0/6 的根因，on 模式 6/6）；`--served-model-name` 未配 alias，
   dsh relay 的 `deepseek-v4-flash-0731` 模型名直连会 404（保留 NVFP4 需配
   served-model-name 或改 relay）。
5. 内存姿态比 EXL3 紧（稳态 3–4G 空闲），MNBT 已砍半换稳定；理论池上限
   （16G 时 2.13M tokens）在 119.6G UMA 上放不下——宣称的内存效率有水分，
   但可用区间内仍优于 EXL3。

## 2026-09-21 终态：保留 NVFP4，对齐 MiaAI 兼容名（用户拍板）

- recipe 增加 `--served-model-name GLM-5.3-Flash-EXL3`（llm-portal 上游映射不动，
  pi/dsh/relay 等按旧模型名访问无感）。重启后 `/v1/models` 确认 served
  `GLM-5.3-Flash-EXL3`、max_len 350000、KV 746,907 tokens / 2.13x。
- 兼容冒烟：curl（EXL3 名）200、reasoning 正常；pi agent
  （private-llm → gb10:8890）端到端出活。
- **上下文窗口 = 350,000 tokens**（recipe 原 500k 在 119.6G UMA 放不下单请求
  校验 3.76G>池内 ~2.9G，降至 350k；KV 池 746,907 tokens）。
- nvtop 显存显示说明（用户问）：GB10 是 UMA，无独立显存。nvtop 的 "GPU MEM
  22.99 GiB" 只计 cudaMalloc 设备侧分配（KV 6G+graph+激活+draft+NCCL）；
  权重 81.4G 以 mmap 文件页驻留（进程 RssFile 81.4G、VmRSS 89.3G，
  b12x loader 走映射而非 cudaMalloc），NVML 对 GB10 报 N/A。真实占用看
  `free -g`（116/119）+ 进程 smaps，nvtop 的 PCIe GEN1@1x 也是无效字段。

## 2026-09-21 补充：llm portal 缓存"未命中"假象修复

- 现象：portal 显示缓存不命中。真相：**引擎缓存一直正常**（当时
  prefix_cache_hits 304,906 / queries 423,179 = 72.1%），但该 b12x fork 的
  chat API 默认不返回 `usage.prompt_tokens_details.cached_tokens`（恒 null），
  portal 按此字段展示故显示 0。
- 根因：fork 的 `--enable-prompt-tokens-details` CLI 参数默认 False（上游新版
  默认 True），completion/responses 路径有该字段构造，chat 路径受此开关控制。
- 修复：recipe 命令加 `--enable-prompt-tokens-details` 重启。验证：同 prompt
  连发两次，第二次 `cached 34/34` 全量命中正确回显。
- 附：ESP32 集群仪表盘主机侧 `cluster-display-status`（gb10 :9108）已改为
  `/v1/models` 自动发现模型名 + enable + linger 常驻；变更已提交
  GB10-DS 仓库并开 PR（johnymoo/Nvidia-DGX#55）。

## 2026-09-21 内存优化调研 + xFusion 固件 capsule 下载（只读调研，未装）

**内存现状计量（两节点）**：均已 headless（multi-user.target，GDM inactive）、
无 swap。Worker_TP0 RSS 89.4G 中 **88.9G 为 Private_Dirty、仅 0.5G 可回收干净页**
（smaps_rollup）——权重+KV+激活全部钉死，稳态 drop_caches 无意义（与
memguard 毒化事件互证）。head MemAvailable 2.7G / worker 5.5G；页面缓存仅
4.7-5.9G。torch 可见 122502 MiB = 119.63 GiB（128G 物理 − ~8.4G 固件/内核保留）。

**外部结论**（NVIDIA 论坛 memory-creep 帖、vllm#46307、vLLM DGX Spark 博客）：
OS 侧已无水分；剩余杠杆仅 (a) `--enforce-eager` 省 ~10-13G 但 decode -3%+，
(b) NVMe KV 分层（#45 正路），(c) KV 6→8G 吃掉余量（NVRM 瞬态风险）。
另：`vm.min_free_kbytes` 现仅 45MiB，若重试 MNBT 4096 可提到 1-2G 做内核地板。

**固件**：两台均为 XFUSION FusionXpark GB10（板 BC67MBSA，AMI BIOS
00.53.02.03 / 2025-11-22，EC 亦 xFusion capsule）——非 NVIDIA 参考机。
论坛证实 OEM carveout 差异 ≈2 GiB（FE/MSI/Asus/Dell/Lenovo 121-121.7 GiB vs
HP/Acer/旧 Gigabyte 119-119.7）；Gigabyte/Asus 曾靠 BIOS 更新拿回 ~2G。
刷 NVIDIA stock FW 不可行（按板签名，cross-flash 变砖风险）。

**已下载（本节主证据，未安装、未重启）**：LVFS 挂有两个待更新（High，均
2026-08-31 发布，release note 只写 "performance and stability" 不保证内存收益）：
- EC `0x0a000001` → `ec_3.5.11.cab`（531 KiB，sha256 d382711b…51c4942）
- SoC FW `0x05000003` → `SOCFW_BIOS_01.53.05.01.cab`（29.0 MiB，sha256
  6d6c3ce1…9700628；文件名证实是 BIOS 家族 01.53.05.01，现跑 00.53.02.03）

URL+sha256 从本地 LVFS 元数据解析并与 `fwupdmgr get-updates` 交叉核对一致，
经 192.168.88.2 代理下载，**双节点均已 sha256 验证通过**：
`gb10:~/fw-xfusion-20260921/`（chriswang）、`gb10-2:~/fw-xfusion-20260921/`
（admin），含 MANIFEST.md（安装顺序：先 SoC/BIOS 后 EC，每次重启一颗；
装后复测 free/torch 判断 carveout 是否缩小；gb10-2 sudo 需密码）。

**Issue 状态同步**：#45/#40/#49/#23 已发状态评论（生产基线变更、NVMe 容量
解锁、验证窗口重置、DS 停用期无法复测）；#52/#13/#34 无新事实未动。

## 2026-09-21 晚：BIOS 升级执行（用户操作）——carveout 收窄实测

- 上文"已下载（未安装、未重启）"状态就此作废：capsule 已进入安装窗口。
- **gb10-2（worker）已完成并实测**：BIOS 00.53.02.03（2025-11-22）→ **01.53.05.01**
  （`/sys/class/dmi/id/bios_version`，2026-07-30 构建）；重启后 `MemTotal =
  127,535,980 kB = 121.53 GiB`（升级前 119.63 GiB）→ **+1.9 GiB/节点**，
  与论坛 OEM carveout ~2G 先例吻合。EC capsule 是否同装未确认（该文件只反映
  SoC/BIOS 家族）。
- gb10（head）：升级进行中（用户口述；SSH 2026-09-21 ~21:50 前后不可达），
  完成后需复测同款数字。
- vLLM 集群两节点容器均已停（升级重启窗口）；vmagent/dcgm-exporter/wireguard
  随 docker restart policy 自启恢复；esp32 状态服务为 user systemd + linger，预期自启。
- 待办：head 完成后 ① 双节点复测 MemTotal/torch total_memory（确认 CUDA 可见
  同步 +1.9G）；② 重启 vLLM 栈（run-recipe 命令不变，KV/util 参数不动即直接多出
  ~1.9G 稳态余量）；③ 可选实验：KV 6G→7-8G 吃掉新余量（NVRM 瞬态风险相应
  缓解，仍需验证 176k+ prefill）。
- 科普报告（execution/glm53-eval/exl3-vs-nvfp4-explainer.html）§1.1/图1-1/§0/
  §7.2/§8/footer 已按 gb10-2 实测更新，head 数字到位后补一行即可。

## 2026-09-21 晚续：gb10 头节点升级完成 + NVIDIA 放出 DS 系 NVFP4 权重（体积判据）

**gb10（head）已回来并验证**：BIOS 01.53.05.01，MemTotal 127,535,976 kB =
121.53 GiB（与 worker 一致，双节点 +1.9 GiB 落定）。vllm_node 容器未拉起，
集群服务停机中，等用户指令恢复。

**NVIDIA 官方 NVFP4 发布潮（HF API ?blobs=true 逐文件核实，经 88.2 代理）**：

| 仓库 | 发布 | 体积 | TP=2 每节点 | 双 GB10 判定 |
|---|---|---|---|---|
| `nvidia/DeepSeek-V4.1-Flash-NVFP4` | 09-16 | **491.1 GiB**（主模型 322G + engram 189G 仍 bf16，48 shard，最大 94.56G×2） | ~245.5 GiB | **装不下**（主模型 161G/节点 > 121.5G 锅，物理判据） |
| `nvidia/DeepSeek-V4-Flash-0731-NVFP4` | 08-31 | **163.5 GiB**（48 shard） | **81.7 GiB** | **可行**，比现役 GLM（87.5G/节点）还轻 ~6G |
| `nvidia/DeepSeek-V4-Flash-NVFP4` | 05-28 | 156.7 GiB（46 shard） | 78.4 GiB | 可行 |

- V4.1 为 552B 骨干 + 196B engram（Reddit 口径，与文件体积吻合）；NVFP4(≈4.25
  eff bit) 主模型 322G > Mia EXL3 2.9bpw 的 ~195G——**EXL3 2.9 仍是唯一塞进
  2×GB10 的 V4.1 形态**；engram 嵌入表 NVIDIA 保守不量化（bf16 保检索精度），
  这是包体膨胀主因。反向印证 §4.2：engram 94.6G/节点冷页按需换 = DS41 长
  prefill 悬崖根源。
- eugr 上游 `recipes/deepseek-v4-flash-0731.yaml`（main 分支 2026-09-21 复核）
  仍指向 `deepseek-ai/DeepSeek-V4-Flash-0731`；用 NVFP4 版需改 recipe 的
  model id + 量化配置（ModelOpt 格式与 GLM Spark checkpoint 同族，b12x loader
  预期兼容，待实测）。
- 行动序（待用户拍板）：① 先拉起 GLM 生产栈恢复服务；② 0731-NVFP4 下载
  （163.5G，aria2c 走代理 ~2h 量级）+ 双端分发 + recipe 适配 + 基准套件
  （menu47/vision/agent 阶梯）。
- 科普报告 §7.2 路径 B/C、§8、footer 已按上述体积判据更新（V4.1=装不下，
  0731=正路）。

## 2026-09-21 深夜：V4.1 上双 Spark 的社区进展复核（用户点名深挖）

**总体判定更新**：官方 NVFP4 包（491G）"装不下"的结论不变（主模型 322G→161G/
节点 > 121.5G 锅，engram 只是次要矛盾）；但社区把可行性边界推进了——
**"剪枝/低 bit 主模型 + engram 走 NVMe"已被证明能装进单台 128G Spark**。

**HF 变体体积梯队**（API ?blobs=true 实测，TP2/节点 为双 Spark 摊分）：

| 仓库 | 总量 | TP2/节点 | engram 处理 |
|---|---|---|---|
| nvidia/DeepSeek-V4.1-Flash-NVFP4 | 491.1 | 245.5 | bf16 189G（官方保守） |
| lvkaokao W4A16-AutoRound | 420.6 | 210.3 | 51.79×2 |
| LibertAIDAI NVFP4 | 399.9 | 200.0 | E2M1 48.78×2（省一半） |
| INCModel3 MXFP4-AutoRound | 383.9 | 192.0 | 48.79×2 |
| diffbot EXL3-2.0bpw | 333.5 | 166.8 | bf16 189G 保留 |
| sayyidfareed Next-DGX-Spark-512K | 289.2 | 144.6 | bf16 189G→NVMe 查表 |
| satgeze EXL3-2.0bpw-Ablit-EngramQ4 | 242.0 | 121.0 | Q4 45.78×2 |

（0xTank FP8-R37-4x-GB10 为空仓库，0 文件。）

**单 Spark 已跑通的证据链**（sayyidfareed K154，基于 0xBakeer 引擎 pin 8b68fdd，
Docker 部署，非 vLLM）：
- 形态：K154/384 专家剪枝（每层固定 154 个，共 6160/15360）+ CB3 3bit 专家
  竞技场 89.16G 常驻 + 注意力 FP4/头 FP8 + engram 203G 全走 NVMe 确定性寻址
  + prefill chunk 256 + DSpark 投机解码；单节点、max_seqs=1。
- 实测（ASUS GX10，121.63G）：512K ctx 验证 524,337 tok、5/5 needle、
  暖解码 27.79 tok/s 中位、TTFT 1.32s、HumanEval 150/164、512K prefill
  147.69 tok/s、深解码 5.69 tok/s、prefill 期间最低余量 7.09G。
- 明示局限：剪枝只在编码/推理负载上验证（无未剪枝对照），"非通用量化"；
  无 1M/多模态验证。

**其他要点**：
- vLLM 官方 0.30+/nightly≥09-10 已合入 deepseek_v41（PR #56228，docker-only），
  含 Engram CPU offload（B300 TP2 配方）——对 GB10 UMA 无增益（同锅），
  NVMe engram 尚无官方 flag；全量常驻需 ~614G（B200/B300 级）。
- deepseek-ai/Engram 官方仓库 = 研究演示（standalone demo，仅 host 内存卸载，
  无引擎集成）。
- satgeze 双 RTX Pro 6000（SM120，与 GB10 同代 Blackwell）vLLM 线路经验可借鉴：
  DSpark 下 prefix cache 需修 retention-mask env；非对称 Blackwell 对上
  NCCL P2P 需禁用；其 2.0bpw+EngramQ4 质量：GSM8K 96%（50 题切片）、
  解码 89-94 tok/s@2K（RTX Pro 带宽级）、1M ctx、vision 过——但 abliterated
  衍生 + 自认未严格测试。
- 对我们两台的映射：K154 单节点可直接 docker 试（worker 闲、NVMe 910G）；
  或 2.0bpw+EngramQ4 双节点 vLLM-EXL3 适配（工程量 + 质量套件自证）。
  两者都未过 menu47/vision/agent 门禁；官方 0731-NVFP4+B12X 仍是最低风险
  的 DS 上栈路线（路径 B）。
- 科普报告已加路径 D + 体积梯队证据行。

## 2026-09-21 深夜续：三信源更新核查（用户点名 mia/tonywild/eugr，聚焦 2×DGX DS4.1）

**mia（MiaAI-Lab）**：HF 权重无更新（2.9bpw@09-13、3.0bpw@09-12 停更；
3.0bpw 实测 204.1 GiB/41 shard，不含 engram shard）。GitHub kit
（MiaAI-Lab/DeepSeek-v4.1-Flash-EXL3-2x-DGX-Sparks，222★）活跃至 09-19：
09-19 prefix retention 默认 4096 tokens（PR#21）+ Responses API 修复（PR#12）；
09-16 22:42 "tune defaults for agent prefills"（晚于或约等于我们 09-17 的
fetch，待 diff 确认）。本地 kit 非 git clone（文件下载），升级需重新拉取。

**tonywild = tonyd2wild/DeepSeek-V4-Flash-Dual-Spark-Recipe（GitHub）**：死胡同。
最后推送 2026-07-13，已标记 deprecated 并指向别的维护仓库；内容是 V4-Flash
（非 V4.1）200K ctx。对 V4.1 无价值。

**eugr**：无 V4.1 动向。最后提交 2026-09-18（b12x lane 内存回归修复等，
我们 09-20 的克隆已包含）；DS recipe 仍只有 0731。

**重大发现：mia issue #23（coolbho3k，2026-09-18）——目前 2×DGX DS4.1 的
最优社区配方**（repo: github.com/coolbho3k/DeepSeek-V4.1-Flash-2x-DGX-Spark，
基于 mia kit 派生）：
- **headless 下 2G 显示保留 RAM 解锁给 CUDA**（GB10 通用；NVIDIA 论坛有细节帖）
  ——他把整个 KV 放这里，分配 1.75G 留 256M 余量
- **3.0bpw 专家**（自量化 coolbho3k/DeepSeek-V4.1-Flash-EXL3-3bpw，主模型其余不量化）
- **DCP2 + FP4 KV**（同 DeepSeek 论文）→ 1.75G 装 **3.1M KV tokens**
- 量化 drafter（coolbho3k/...DSpark-EXL3-3bpw，accept 仅 −1%）
- 实测：**1M ctx、C6（6 路同时 500k 会话）、vision 保留**；性能"与 mia 配方
  相近、略慢"（更重量化）
- 评论："Thank you for unlocking 1M context"

**配套实测知识（issue #19，ZackO2o）**：MNBT 1024→1536 使 head boot
MemAvailable 0.09→3.50 GiB（更大 chunk 反而更省——调度 pass 数主导；
1536 也是 vision tower 必需值）；gmu 升降只是"挪墙"不拆墙。

**风险项（issue #22，calvarado2004，未解）**：shipped defaults 下两个并发请求
死锁（shm_broadcast 超时→243s 后 HTTP 500，需重启）。我们 9/17 用
MAX_NUM_SEQS=4 跑过 c2/c4 并发无死锁——差异点待查，恢复部署后应尽早回归测试。

**自己动手的把握度评估（对用户的回答）**：
- 直接采 coolbho3k 配方 + 我们的门禁套件（menu47/vision/agent 阶梯/并发回归）：
  **把握高**。我们的 mia kit 运维经验 1:1 迁移；缺的只是他的 3bpw 权重下载
  （~204G，代理 aria2c 2-3h）和 kit 重新拉取。预计 1-2 个窗口。
- 在其上调优/回移植 FP4 KV + display unlock 到我们现有 2.9bpw 权重：
  中等（混搭来源的兼容性未知）。
- 自研 NVMe engram 查表或 K154 双节点化：中低，不建议先走。
- 前置事实：集群现停机（BIOS 升级后未拉起）；worker 的 DS41 权重在 x570
  归档（恢复命令在 MANIFEST）；GLM NVFP4 栈回滚容器在位。

## 2026-09-21 固件升级 + 上游原参数窗口（KV 8G / MNBT 4096 / 500k）

**固件（双节点全 Success）**：xFusion LVFS 三件套——BIOS 01.53.05.01（SoC FW
capsule）、EC 3.5.11（0x0a000001）、USB-C PD 5.22。**内存 119→121 Gi
（torch 119.63→121.63 GiB），论坛说的 2G carveout 真拿回来了**。capsule 存档
两台 `~/fw-xfusion-20260921/`（含后备中间版本+MANIFEST）；gb10 的 ssh 公钥已
装入 x570 authorized_keys（备份通道，可随时撤销）。

**权重丢失与恢复（教训）**：固件重启清空了 /tmp/hf-nvfp4（175G 权重曾在
/tmp——失误）。恢复：重下到持久路径 `gb10:~/models/hf-nvfp4`（hf_transfer
~46MB/s，88 分钟）；pin-sha 下载不产生 refs/main，镜像内 huggingface_hub
1.32.0 离线解析 main 失败 → 补 refs/main + recipe 接线 `--revision <sha>`；
launch-cluster.sh 加第三个本地补丁 `HF_CACHE_DIR_WORKER`（worker 挂载源覆盖，
.orig3 备份）。worker 副本 `gb10-2:~/models/hf-nvfp4`（46 shards 校验一致）；
**x570 备份 `/mnt/LLM/glm-nvfp4/` 同步校验通过**（今后 rsync 加 --no-group
避免 exit 23）。

**新栈（上游原参数）**：KV 8G = **1,061,538 tokens，2.12x @500k**；MNBT 4096
过启动检查（旧 119.6G 时 500k 检查 3.76G>3.13G 不过，+2G 后全过）；500k 上下
文激活。MemAvailable 稳态 ~250MB（旧 6G KV 时 ~2.7G）——贴边但全程无 NVRM。

**测试方案 v2**（`execution/glm53-eval/agent-dual-compaction-plan.md`）：
双并发增长阶梯（bench_agent_context.py --agents N）+ pi 双 agent 到压缩
（run_pi_dual_compaction.py，非 codex）。

**基准对比（新=上游参数，旧=KV 6G/350k/MNBT 2048/119.6G）**：

| 项 | 旧 | 新 | 判读 |
|---|---|---|---|
| Leg A 双 400k 阶梯 | —（旧只跑到 176k solo） | 412 请求 10.6min，TTFT p50 3.06 / **max 8.51**，0 悬崖，**缓存保留 99.03%** | 双长请求无悬崖 |
| ≤176k 深度 p50（公平点） | solo 1.51 | 双并发各 2.67 | 每流并发因子 1.77x（近线性） |
| 旧 sibling 模式 max TTFT | 66.4s（悬崖尾） | （新场景）8.51s | 最坏情况 ~8x 改善 |
| Leg B pi 压缩 | — | 稳态轮 2.0-2.4s；~284k（窗口 95%）触发压缩；**压缩轮 165s**；压缩后 37.7k 上下文、冷启 19.8s | 客户端摘要成本为主 |
| decode prose | 29.8 tok/s (acc 0.40) | 31.7/30.4 (acc 0.44/0.41) | 持平略好 |
| decode structured | **55.0 tok/s (acc 0.91)** | 33.1/31.3 (acc 0.46/0.42) | **回归 -40%，待隔离**（同 prompt 同权重；疑 boot 期 humming GEMM autotune 差异或 MNBT 4096 调度） |
| 并发 struct c2/c4, prose c2 | 88.1 / 133.7 / 42.2 | 85.4 / 133.4 / 41.6 | 持平 |
| 冷 prefill 阶梯 | 8k 1623 … 256k 1716 | 16k 2017 / 64k 2016 / 128k 1979 / 256k 1924 / **350k 1888** | **+8~24%**，MNBT 4096 无 NVRM |
| vision/menu | on 质量 6/6，menu on 37-38，off 32-38 | on 质量 6/6，menu on 39/47，**off 47/47** | menu 更好（off 满分；新旧 runner 评分路径可能不同，存疑标注） |

**建议**：采纳上游原参数为新默认（KV 8G / MNBT 4096 / 500k）。收益：500k 上
下文 + 双 agent 400k 无悬崖 + 前缀保留 99% + prefill +10~24% + menu 更好；
代价：structured 微基准 decode -40%（prose 持平，开放问题：下次窗口做
MNBT 2048 单变量 A/B 隔离）、MemAvailable ~250MB（阶梯需 --mem-floor-mb 150）、
pi 压缩轮 165s（客户端侧）。回滚：recipe 三个参数改回 + 原地重启即可。

**遗留**：pi 压缩检测器在 a0 有误报（"compact" 子串扫描过宽，待收紧为
精确类型匹配）；Automations 页的"NVFP4 下载兜底检查"cron 需手动删除；
旧 run 的 menu47 与新 vision_compare 评分口径待统一。

### 2026-09-21 拟调整（待用户确认后执行）：KV 8G → 7G，max_model_len 保持 500k

- 结论：max_model_len 不构成预留（KV 按 pin 字节计），单独调 400k **不省内存**；
  腾内存唯一旋钮是 kv_cache_memory_bytes。8G→7G：MemAvailable ~250MB→~1.25G，
  KV 池 1,061,538→~928,800 tok（1.86x @500k），真实场景（pi 568k / 双 agent
  800k）全在池内，仅 2×500k 压力档出局；全部基准数字不受影响（KV 容量只定
  并发上限）。保持 500k 不动（不花内存，留上限能力）。
- 等待用户确认后：改 recipe 一行 + 重启（配置修改与重启分开执行）。
- structured decode -40% 隔离实验（MNBT 2048 单变量）留独立窗口。

### 2026-09-21 补测：hermes 真实任务 + 顶格冷 prefill + 上游差距分析

**hermes GLM 腿 3/3 通过**（新配置 vs 昨日基线，同 3 个冻结 cron 任务）：

| 任务 | 昨日墙钟 | 今日墙钟 | uncached prefill | decode TPS |
|---|---|---|---|---|
| codex-quota-reset | 140.5s | **83.3s (−41%)** | 1028→1083 | 27.8→29.1 |
| daily-stock-price-monitor | 189.4s | **89.9s (−53%)** | 1272→1402 | 30.1→27.2 |
| hermes-version-check | 93.9s | **56.8s (−40%)** | 1041→967 | 26.0→27.7 |
| 合计 | 423.8s | **230s (−46%)** | — | — |

decode/prefill 持平略好，墙钟大降主因 agent 轨迹更短（真实任务方差大，存疑标注）
+ 大池子保住了跨任务前缀缓存（单任务 cached 最高 319k tokens）。

**顶格冷 prefill**：400k 档实际 447,414 tok（1849 tok/s）✓；440k 档实际
**492,514 tok（98.5% 上限）1827 tok/s** ✓。500k 档 400 = filler 超标被
max_model_len 拒绝（测试具问题，非引擎故障）。

**hermes 坏因与修复**（x570）：hermes-agent 上游新代码用 possessive
quantifier（`++`/`*+`，需 Python 3.11+），x570 是 3.10.12 → import 即崩；
且调用必须走 venv 包装器 `~/glm53-hermes/hermes-venv`（系统 python 缺
openai）。已本地补丁 redact.py 两处正则（.bak-20260921 备份，git pull 会
覆盖需重打）+ 用 HERMES_BIN=hermes-venv 调用。9-19 的 run 目录无 run.json，
昨日"3/3"基线实际出自 workspace 提交 d81131e 的存档。

**与上游（eugr/spark-vllm-docker）差距总结**：
- 配置差异仅剩 4 项（全部有意为之）：`--served-model-name`（portal 兼容）、
  `--enable-prompt-tokens-details`（缓存回显）、`--revision` pin（供应链）、
  **KV pinned 8G**（上游模板从未引用该占位符=死参数，实际跑 util 0.87 自动
  分配 → UMA 上会自动吃 ~15G+ KV，正是论坛 memory-creep/OOM 模式；我们 pin
  8G 是有意的安全替代）。
- 数据 vs 上游宣称：冷 prefill 宣称 1600-2000 → 我们 1827-2018 **达标**；
  decode 宣称 ~90 tok/s（口径不明）→ 我们 27-33。decode 差距本质是
  acceptance 差距：昨天 structured accept 0.91 时跑到 55 tok/s，今天同 prompt
  同权重 0.46 → 33。**唯一实质 open gap = structured acceptance 回归**，
  下窗口 MNBT 2048/4096 单变量 A/B 隔离。

### 2026-09-21 中文散文 decode 补测（方法论沉淀 bench_decode_zh.py）

表格"散文"行是英文任务（hash map 讲解），跨列可比。中文实测结论：
- 模型中文行为：中文提问先长英文 reasoning（thinking on/off 皆然；off 时
  正文也英文，语言遵从性差——模型行为非引擎问题；技术题 1500 tok 仍全是
  英文思考）。
- 中文正文 decode（轻思考写作任务，reasoning/content 分相计时）：
  ~45 tok/s（est 口径：usage 按字符比折算）/ 85-138 chars/s；样本
  "秋天的校园"输出为地道中文。
- 引擎 token 生成速度与语言无关；中文日常使用（pi thinking high）的体验
  瓶颈是英文 reasoning 长度（21s 思考 vs 5s 中文正文），不是 decode 速度。
