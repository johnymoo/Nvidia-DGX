# 20261215-tf-ds41-1214 — DeepSeek-V4.1-Flash-1214 EXL3 (2× GB10)

状态:**生产(gb10,2026-12-16 起)**,变体 `derisked`。验证记录见 `planning/03-core/13-gb10-ds41-1214-validation.md`。

| 项 | 值 |
|---|---|
| 配方 | MiaAI-Lab/DeepSeek-V4.1-Flash-1214-2x-DGX-Sparks `67f7fe4`,克隆在 `~/project/dsv41-1214-tf`,本机覆盖 `scripts/local.sh`(副本 `gb10-local.sh`) |
| 引擎 | ashhart/TensorFold `83b5b7f1` + 补丁 0001–0076 + **0081**(上游 PR #189,含图前缀缓存),镜像 `tensorfold-dsv41:dsv41-mul1-tp2-132e8c093f4e`(2026-12-16 22:35 起;此前 `9138fe74f19f`,仍保留可回滚) |
| 权重 | derisked `Mia-AiLab/DeepSeek-V4.1-Flash-1214-DERISKED-EXL3-v3-2.9bpw@74ebd4e1`(stock `…-EXL3-v3-2.9bpw@d6b31baf` 保留)+ Engram 分片 47/48 |
| 服务 | :8890,CONTEXT 524288 / POOL 1572864 / **PARALLEL 4** / **KV_SPLIT 0**(1 会触发上游 #173 BOS 洪泛)/ SESSION_SLOTS 1 |
| 视觉 | sidecar 在 **worker**(`VISION_ON_WORKER=1`,CX7 192.168.192.198:18950,2026-12-16 23:04 起;`compose-up.sh` 先把 head 的 tools/vision 同步到 worker);glibc 调优(上游 PR #201)+ 256 MiB LRU 嵌入缓存(上游 PR #206,本地补丁见 `recipe-patches/`) |
| 内存 | memguard 软线 2.0 GiB / 硬线 1 GiB;启动前 head `compact_memory`(worker 无 sudo -n,跳过) |

## 本地对配方的修改(升级配方前先确认上游是否已合入)

- `zig/patches-upstream/0081-dsv41-0081-image-prompt-cache.patch`:上游 PR #189 @ `592122fce6`(未合入)。只覆盖整段 prompt 路径,
  **不要同时开 `TF_DSV41_PREFILL_PIECES`**。镜像 hash 随补丁集变化:有 0081 = `132e8c093f4e`,无 = `9138fe74f19f`。
  回滚:删掉该补丁,把 profile 里 7 处 tag 换回 `9138fe74f19f`(备份 `*.bak-pre-0081`),`SKIP_PREPARE=1 VARIANT=derisked bash active-profile.sh`。
  构建用 `build-0081.sh`(与 prepare.sh 同参数 + 代理 build-arg;Ubuntu 源放进 no_proxy,经代理会随机 502)。

- `tools/vision/vision_encoder.py`:应用 `recipe-patches/pr206-vision-lru-cache.vision_encoder.diff`(基线 blob `173530c5`;原文件备份 `vision_encoder.py.orig-173530c`)。
  compose 编排不走 start.sh,所以 PR #201/#206 的 start.sh/config.sh 部分在本 profile 里体现为 `compose.head*.yml` 中 vision 服务的
  `MALLOC_*` 环境变量与 `--cache-mib 256`。
- 验证(2026-12-16):同一张图第二次请求 vision 日志 `701 ms → 1 ms (cached)`,回答一致。

## 切换步骤(历史:2026-12-15 首次切换)

1. 权重就位(可提前做,不停服务):`bash transfer-from-x570.sh`
   —— 等 x570 上 `ckpt.status` 为 `aria2=0 verify=0` 且 ModelScope 下载结束;~390 GiB 进 head,~198 GiB 经 CX7 预拷 worker。
2. 窗口内激活:`bash active-profile.sh`
   —— 停全部栈 → 上游 `prepare.sh`(首次:Zig 镜像构建、镜像拷到 worker、rank0/1 Engram 打包、Triton AOT;需安静主机,预计 1h+)→ `compose-up.sh`(sidecar → rank1 → rank0 → 就绪 → memguard → 烟测)。
3. 回滚:`ABLIT=1 bash ../20261111-tf-ds41-1017/active-profile.sh`(1017 的镜像/权重/rank-cache 均未动)。

## 文件

- `compose/compose.head.yml`(vision + rank 0)、`compose/compose.worker.yml`(rank 1,经 `DOCKER_HOST=ssh://admin@192.168.88.198`)
- `compose/tf-engine.env`:144 个引擎变量,由 `gen-engine-env.sh` 从上游 `DRY_RUN=1 ./start.sh` 生成;改 `local.sh` 或升级配方后重跑。
- seccomp profile 由 compose 在客户端读取(已用 worker 实测),两端都用 head 路径。
- `local.sh` 的 `WORKER=admin@192.168.192.198`(CX7):prepare.sh 向 worker 的镜像拷贝 / Engram r1 / 权重 rsync 走 200G 链路;两台都保留本地副本(Engram 不能走 NFS:随机读 ~940us vs ~90us,prefill 减半)。compose 的 DOCKER_HOST 仍走 LAN 地址,只是控制面。

## 待切换时实测确认

- 加载后可用内存(上游 1M 窗口下约 5.4 GiB/台;head 另有 vision sidecar ≤6 GiB 与其它服务)。若宽裕再考虑 CONTEXT=1048576(改 local.sh → gen-engine-env.sh → 同步 compose 的 `--context` 与 assets 目录名 ctx 后缀)。
- 1017 的 spill/KV-shard 长会话特性在 1214 配方中换成了 sessions(`TF_DSV41_SESSION_DISK_GIB=64`)。

## 变体 VARIANT(2026-12-15 增加)

| VARIANT | checkpoint | 说明 |
|---|---|---|
| `stock`(默认) | `Mia-AiLab/DeepSeek-V4.1-Flash-1214-EXL3-v3-2.9bpw@d6b31baf` | 官方 1214 |
| `derisked` | `Mia-AiLab/DeepSeek-V4.1-Flash-1214-DERISKED-EXL3-v3-2.9bpw@74ebd4e1` | Blackfrost DWM(α=4.0,无 SFT)去拒答版的 EXL3;作者自测 443 题非拒答 93.91%、Cyber-10 10/10;**非 abliterated,仍有少量拒答**;2026-12-15 新发布,未经第三方验证 |

- 两个变体共用镜像、Engram 47/48(与 base 逐位相同)、引擎参数(`tf-engine.env`,dry run 只差模型名);各自的 assets/prepared/sessions/cache 目录按模型名分开。
- 权重:`VARIANT=derisked bash transfer-from-x570.sh`(只拷 checkpoint)。
- 激活:`VARIANT=derisked bash active-profile.sh`;第一次切到某个变体时 prepare.sh 会为它生成 assets(镜像/Engram 已有则跳过)。
- 服务名两者都是 `DeepSeek-V4.1-Flash-1214`(与 1017 ablit 做法一致),ACTIVE 文件记录 variant 与权重。

## 2026-12-16:配方 f0e2a37 + fulander 调优(切换前应用)

- 配方 `f740dc9 → f0e2a37`(上游:FLOOR 3.5/2.0、SERVE_DIP 2.0、vision 释放 CUDA cache、VISION_ON_WORKER),另加一行本地补丁把 `SESSION_SLOTS` 传给引擎(fulander 的做法,= 上游 1c2f611)。镜像不变 `c2340e605303`(从 fulander 只读拷贝)。
- `local.sh` 新增(fulander 实测):`POOL_TOKENS=1572864`、`SESSION_SLOTS=1`(PARALLEL=4 下前缀 KV 复用)、`SESSION_RAM_MIB=64`、`VISION_ON_WORKER=1`(sidecar 在 worker 192.168.192.198:18950)、`MEMGUARD_GIB=2.5`。
- compose:vision 服务从 head 移到 worker 文件;compose-up 先 tar 同步 tools/vision 到 worker 再起 sidecar(等待 ≤300s)。
- 后续:上游 67f7fe4 起需新镜像(补丁 0075/0076 进 image hash);有镜像后升级 = 改配方 + gen-engine-env + 换 compose 镜像 tag + 重新激活。
