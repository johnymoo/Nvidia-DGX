# TF 0.6.0 升级与结果(2026-10-02,已激活验证通过)

承接同日上午的上游侦察(MiaAI-Lab/GLM-5.3-Flash-EXL3-2x-DGX-Sparks-TensorFold,现网配方落后 4 个小版本)。
用户指令:先拉镜像、备好升级 profile,**确认后才激活验证**。本笔记记录已就绪物与激活计划。

## 上游更新要点(72c64ca → 92bf731,v1.2/v1.3/v1.3.1/v1.3.2)

- **引擎 TF 0.5.0 → 0.6.0**(新镜像,53 patches,其中 3 个被收编进引擎:idle doorbell、
  `TENSORFOLD_MEMORY_RESERVE_GIB`、`TF_GLM_MTP`;TensorFold 自 0.6.0 转 Apache-2.0)。
- 修 #6 RoCE 首启 all-gather 超时(NCCL barrier 预热 + `TF_ROCE_WAIT_S=20`)——我们 10-01 在
  start.sh 里手工硬化过的同类问题(commit 789858b),上游给的是正解。
- #2 坏 tool call 历史不再毒化会话;截断 tool call 永不下发(流式每 2s 空 delta 保活)。
- `TF_GLM_MULTI_LONE` 默认 1→0(交替会话缓存保持 0%→98.1%);`TF_GLM_CACHE_ENTRIES` 8→32
  (+~1 GiB);`KV_POOL_GIB` 默认 11→12.5;`MAX_TOKENS` 默认 4096→32768;medium 档原生降 high
  (我们 dsh wire 映射的手工绕过变成无害冗余);logprobs/top_logprobs/n>1 → HTTP 400(TF 0.6.0 行为)。
- #9 CX7 地址自动探测(我们用不上,local.sh 已硬编码 FABRIC_PEER);#15 xet blob 同步修复;
  #8 双机镜像按内容比对(正对我们 overlay2↔containerd 的怪癖,`IMAGE_LABEL_MATCH` 变量已删除)。
- #18 文档:DENSE=q4 非英语短代码题丢收尾(12/48 vs fp8 1/48)。**我们未覆盖 DENSE,现网即 q4**;
  盲评/CMMLU 高分通过,但中文场景若有个别回复顶满 max_tokens 需联想到此项。升级不改 DENSE,门禁时观测。

## 已就绪(全部只增不删,现网未动)

| 物件 | 位置 | 状态 |
|---|---|---|
| v0.6.0 镜像(digest `22789f0c`,label `ae8d1c789b47`) | gb10 `tensorfold-glm53:v0.6.0` | ✅ 与 v0.5.0 共享 base 层,实拉 ~240 MB |
| 同上 | gb10-2 `tensorfold-glm53:v0.6.0`(Id `7418fc7c81c9`,containerd) | ✅ save\|load 走 CX7,已打 tag(免首启再转存) |
| 配方 HEAD 92bf731 独立目录 | gb10 `~/project/glm53-miaai-tf-v06` | ✅ `scripts/local.sh` 本地化(同现网,去 `IMAGE_LABEL_MATCH`) |
| overlay http.py(usage-chunk 修复移植到 0.6.0 基底) | `~/project/glm53-miaai-tf-v06/overlay/` | ✅ py_compile 通过;正本已同步工作区 |
| start.sh 挂载 overlay(rank0 only) | 同上 `overlay/start.sh.diff` | ✅ bash -n 通过;原版备份 `start.sh.pre-stream-usage` |
| 升级 profile | gb10 `~/project/LLM/profiles/20261002-tf-miaai-tf060/` | ✅ 互斥停启 + 8890 校验 + ACTIVE;工作区正本同步 |

预检结论:
- **http.py usage 收尾形态在 0.6.0 未变**(usage diff 为空)→ #216 修复仍需 overlay,已按新基底重做
  (0.6.0 的其他 http.py 变化:model_ids 列表、reply_model、logprobs 透传、metrics 路由重构,均不冲突)。
- **prepared 能否复用未知**:引擎两版间 277 个文件有差异,无显式格式标记。首启若不认 0.5.0 的
  prepared(77G Mia)会自动重建(单机 ~1h 级,磁盘够:gb10 余 2.2T、gb10-2 余 452G)。激活脚本等待上限 90 min 已覆盖。
- 准备在 `~/.cache/glm53-tf/prepared`(Mia/neko/drafter 三份共存 154G)与两版配方目录无关,共享。

## 激活计划(等用户确认)

1. `bash ~/project/LLM/profiles/20261002-tf-miaai-tf060/active-profile.sh`(自动:停旧栈 → prepare 差量校验 →
   rank1/rank0 起 → 8890 就绪)。首启重点看:prepared 是复用还是重建、RoCE 首启 gather 是否稳(#6 修复生效与否)。
2. 门禁套件(portal 同口径):decode struct/prose c1、cc4 struct/think、prefill 16k/32k、exact 10/10、
   canary 稳定性。对照基线 = 10-01 MiaAI 栈数字(decode struct 115.1 / cc4 struct 289.0 / cc4 think 235.3 / prefill32k 1610)。
3. 专项观测:
   - 流式 usage chunk 直连 + 过 portal 各两连发(fill → cached hit),portal DB 落库 cached_tokens 恢复;
   - effort 探针 17×23(medium 现在原生降 high,确认与 dsh wire 映射叠加后行为不变);
   - MAX_TOKENS 新默认 32768:不带 max_tokens 的请求不再 4096 截断;
   - adapter 计数器(mtp_drafted/accepted、kv_cache_usage_ratio)在 0.6.0 下是否照常上报;
   - logprobs/n>1 是否有调用方中招(预期无);
   - DENSE=q4 非英语收尾(#18):挑几条中文短代码题看是否顶 max_tokens。
4. 判定达标 → 更新 ACTIVE 记录、本笔记、03-core cutover 文档;不达标 → 一键回滚。

**回滚** = `bash ~/project/LLM/profiles/20261001-tf-miaai-recipe/active-profile.sh`
(v0.5.0 镜像、旧 overlay、prepared 全在;prepared 若被 0.6.0 重建过,回滚首启可能再重建一次,时间另计)。

## 遗留 / 不跟

- jayleaton 原仓库也在动(W18-W21,patch 0570-0620、b11 镜像),仅作回滚 profile 留存,不跟。
- ashhart/TensorFold#216(usage chunk)维护者未表态;若后续收编,本 overlay 可退役。
- MULTI_LONE=0/CACHE_ENTRIES=32 虽在 v0.5.0 镜像上也可能生效,但不单独给现网热改——随 v06 一起上,
  避免现网无窗口变更。

## 激活与门禁结果(2026-10-02 09:55-10:40,窗口内完成)

**激活**:09:55 启动 active-profile.sh,prepare 差量校验(镜像双机一致、快照本地兜底)、10:00:59 ACTIVE。
首启三观察项:prepared **被 0.6.0 直接复用**(77G Mia 无重建写入,免 ~1h);RoCE 首启 gather 一次过(#6 修复代际,
无需我们 start.sh 的老硬化);新镜像 CUDA 扩展编译一次 ~4min(tensorfold_glm_exl3_v19,按镜像缓存)。

插曲:prepare.sh 容器内下载分支不认 HF_HUB_OFFLINE,两仓库各烧一轮 ~2.5min connect timeout——掐掉第二只
容器强制本地兜底后,已把"钉定快照在本地即跳过 Hub"的 short-circuit 打进 v06 prepare.sh
(备份 prepare.sh.pre-offline-first,diff 正本 `execution/llm-profiles/20261002-tf-miaai-tf060/prepare-offline-first.diff`,
上游 issue/PR 候选)。

**门禁(portal 同口径,results-tf060-mia vs results-miaai-mia=10-01 基线,3 run 均值)**:

| 口径 | tf060 | 10-01 基线 | Δ |
|---|---:|---:|---:|
| decode struct c1 | 114.5 | 115.1 | −0.5% |
| decode prose c1 | 62.7 | 63.1 | −0.6% |
| cc1/cc2/cc3/cc4 struct | 108.5/167.6/231.9/291.3 | 106.7/151.9/227.9/289.0 | +1.7%/+10.3%/+1.8%/+0.8% |
| cc2/cc4 prose | 112.7/154.8 | 103.9/169.5 | +8.5%/−8.7% |
| cc4 think (800tok) | **267.6** | 235.3 | **+13.7%** |
| prefill 8k/16k/32k/64k/128k | 1714/1795/1820/1780/1694 | 1660/1710/1596/1569/1543 | +3~14% |

**专项全过**:
- needle 60k 冷查 **10/10** 正确(58,973 tok,~0.149s/tok prefill);
- 流式 usage chunk:直连与经 portal 均为 finish chunk(无 usage)→ 独立 usage chunk(含
  prompt_tokens_details.cached_tokens)→ [DONE],overlay 在 0.6.0 上工作正常;
- 交错会话缓存保持(2 会话×4 轮真历史累积):warm 轮 **93-95%**(MULTI_LONE=1 时代 ≈0%,上游 98.1% 口径);
  引擎 env 实查 TF_GLM_MULTI_LONE=0、CACHE_ENTRIES=32、CACHE_GIB=12.5、DENSE=q4 全部生效;
- effort 5 档:none→off(3tok)/low=medium=high→轻档(4tok,**medium 原生降 high 生效**,旧栈为 max)/max→重档(92tok);
  dsh wire 映射(medium 显式发 high)叠加后行为不变;bench 的 chat_template_kwargs.enable_thinking=false 正常关思考;
- DENSE=q4 中文短代码 **8/8 finish=stop**,无 #18 式丢收尾;
- metrics 路由与 adapter 计数器(mtp_drafted_total、kv_cache_usage_ratio)0.6.0 下原样;
- 两 rank 日志 0 NCCL/OOM/fatal;门禁 10 个结果文件 0 错误记录。

**判定:adopted。** 生产 ACTIVE = `20261002-tf-miaai-tf060`(92bf731 / TF 0.6.0 / Mia 024db9f7),
台账已记 `11-gb10-config-ab-ledger.md` tf060-engine-upgrade 行;回滚 = 激活 `20261001-tf-miaai-recipe`。

**遗留**:cc4 prose −8.7% 单腿未复测(下次顺手重跑一腿确认);MAX_TOKENS 32768 默认未做长 gen 实测
(config 验证);DENSE=q4 #18 保留关注;#216 等 ashhart 表态后定 overlay 去留;jayleaton 线不跟(W18-W21)。

## 两 profile 温启动复核 + x570 冷备(同日 14:20-15:00,用户指令)

**测试(零编译零下载三连)**:
1. v06 温启动(stop→start→ready):**141s**,0 编译、0 prepare(marker 一致跳过,下载不可能发生);
2. 切 uncensored 档 `20261001-tf-jayleaton-prod`(jayleaton+neko):引擎 **42s 就绪**("ready after 42 s",
   canary 78.8 tok/s),内核缓存走顶层 `{torch_extensions,triton}`,与 v06 的按镜像哈希子目录
   (`ae8d1c789b47/`)互不覆盖 → **两栈来回切都无编译**;0 下载;
3. 切回 v06:**141s**(与 1 完全一致,路径确定),ACTIVE/health 恢复。

**实测发现与修复**:jayleaton 栈 MEM_GATE_GIB=100 卡 worker(v06 停后仍有 22G page cache,
无 sudo drop_caches 被拒,serve.sh 门禁循环 ~370s)。修复 = worker `~/.local/bin/fadvise-free.py`
(posix_fadvise DONTNEED,96→115G 实证),已固化进该 profile 的 active-profile.sh
(gb10 正本 + 工作区,含 .pre-fadvise 备份)。修复后一键切换预期 ~1.5-2min。

**内存记账备注**:v06 运行中 worker `used` ~109G 但进程 RSS 仅 8.6G/AnonPages 9.1G——GB10 统一内存下
GPU 权重的记账形态(nvidia-smi 内存栏亦 N/A),停栈即回落,非泄漏;不要在栈运行时跑 fadvise(无意义)。

**x570 冷备(/mnt/LLM,LAN ~172MB/s)**:
- `GLM-5.3-Flash-Uncensored-EXL3/` 164G — 已在(10-01 字节级校验),复核一致;
- `GLM-5.3-Flash-DFlash2-drafter-7d74cdd/` 2.34G — 本日新增(13.6s);
- `GLM-5.3-Flash-EXL3-TR3-4bpw-024db9f7/` 175,715,854,761 B(144 文件)— 本日新增,双侧
  find 清单(文件名+字节数)diff 完全一致 ✓。**x570 是 NFS 卷:rsync 用 `-rLt` 别用 `-a`**
  (chgrp 必失败报 code 23,数据无碍;find 对账源侧要 `-L` 跟 HF 快照的符号链接)。
两 profile 任一栈重装/恢复路径:HF cache 从 x570 拷回 + prepare(镜像 GHCR 重拉或本地镜像保留)。
