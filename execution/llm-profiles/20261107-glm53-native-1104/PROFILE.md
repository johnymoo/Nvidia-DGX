# Profile: 20261107-glm53-native-1104(已实测,**用户确认回滚 v110**,保留为 prepared 备件)

## 定位

新配方 **GLM-5.3-Flash-DGX-Sparks-1104**(@02dac38,官方已宣布取代 EXL3 Python 配方线):
**TensorFold 原生 Zig/CUDA 引擎** `f350cd3e`(≈v1.1.9 线)+ **108 patches**,镜像
`tensorfold-glm53-spark:3596382945a8`(3.73 GB,sha256:99b909ba),EXL3 4bpw + DFlash2 草稿。
权重:**与现网 v110 完全相同的 Ablit@57edefd2**(本地 HF 快照硬链接农场,零下载;
官方非 Ablit pin 76c0b517 与本地 078455ff 逐字节一致,仅多一个 LICENSE 文件)。
DFlash2 更新到新 pin **bf582e4e**(model.safetensors 内容有变,同尺寸 2,233.7 MiB,sha 校验过,双机就位)。

## 启动机制

不走 compose:配方自带 `start.sh`(检查→构建→发 worker→双 rank→健康等待→smoke)。
`scripts/local.sh` 本地化(工作区正本即本目录 active-profile.sh + stop-stack.sh):
- `WORKER=admin@192.168.192.198`(fabric);`WORKER_MODEL_DIR/WORKER_DFLASH2_DIR/WORKER_CACHE_DIR`
  显式指到 `/home/admin/.cache/aevonix-glm53/...`(worker 家目录不同,默认会 mkdir /home/chriswang → EACCES)
- `MODEL_SOURCE=local` + 硬链接农场 `~/.cache/aevonix-glm53/model-ablit-57edefd2`(HF 快照逐文件硬链接
  + `.revision`;snapshot 的相对符号链接不能直接挂载)
- `PORT=8890` `PARALLEL=8` `CONTEXT=auto`(实得 1048576)`KV=fp8` `DENSE=q8` `HEAD=q8`
  `PROMPT_CACHE_GIB=8`(引擎实发 7.7)`CACHE_FIRST=1` `CLEAR_THINKING=0`(对齐 v110)`MIN_AVAIL_GIB=95`
- 构建本地化:`docker/Dockerfile` 五处网络下载改为 COPY 预取件(zig/jpeg-turbo/webp tarball +
  xgrammar v0.2.8 + TensorFold@f350cd3e 源码树,sha/commit 全校验;`.dockerignore` 白名单同步放行)
  ——起因:daemon 拉取通道经 mihomo 对 docker.io/nvcr.io 均卡死,BuildKit 元数据解析返 HTML;
  基础镜像 `nvidia/cuda:13.3.1-{devel,runtime}-ubuntu24.04` 经 daocloud/NGC/aria2+OCI 组装本地入库存

## 验证套件(2026-11-07,vs v110 同口径基线)

| 项 | v110(基线) | 1104(native) | 判定 |
|---|---|---|---|
| decode c1 greedy | 53.9 ×3 | 46.2 ×3 | **−14%** |
| decode c1 sampled(新增测试项) | 62.3–62.7 | 42.6–50.0 | −20~32% |
| decode 35k(新增测试项) | 107.7–107.9 | 89.0–89.2 | **−17%** |
| 35k 冷 prefill TTFT | 17.36s | 18.71s | +7.8% 慢 |
| 61k 冷 B1 | 29.45s | 32.43s | +10% 慢 |
| 61k B2/B3 复用 | 1.03/0.31s(hit 98.3%/99.0%) | 3.16/0.66s(hit 92.4%/99.0%) | 落后 |
| 0077 kept-cap 探针 | PASS 0.29s/0.94(ratio 0.31) | **FAIL 1.94s/0.88(ratio 2.21,re-read)** | **共享前缀复用缺失** |
| 小 prompt replay(502 tok) | cached=448 | cached=0 | 同上(大 prompt 复用正常) |
| cc8 prose agg | 228.5/282.7/204.9 | 203.0/207.9/207.9 | −10~26% |
| cc4 prose agg | 100.7/101.9/180.2 | 143.0/144.2/144.0 | 中位数占优(双侧噪声大) |
| usage chunk 形态 | choices:[] | choices:[](形态一致) | litellm 兼容形态达标 |
| 双 rank 日志 | — | 0 NCCL/OOM/fatal | 干净 |
| 启动 | 296s(compose) | ~7-8 min(start.sh,含权重加载+图捕获;无 JIT 编译) | — |

- prompt cache 资金到位:7.7/8.0 GiB(启动日志确认);0077 失败是共享前缀复用行为差异,非配置不足。
- N/A 项:validate_0054 / validate_v14_features(Python 引擎补丁行为,native 不适用)。

## 结论(2026-11-07;**已定:回滚 v110,本 profile 保留备件**)

**1104 在本机全口径测试项上落后现网 v110**(单流 −14%、采样 −20~32%、35k decode −17%、
prefill +8~10%、cc8 −10~26%),且 agent 效率关键的共享前缀复用(0077/小 prompt replay)不达 v110 水平;
仅 cc4 中位数占优(双侧噪声大)。上游宣称的 native +32% 是对"原版 Python v0.6.0"的增益,
而 v110 已带 v1.10 的 96+1 补丁栈(0085/0086 长上下文、NUCLEUS_UNION 等),已反超。
**用户确认(2026-11-07):回滚 v110**——回滚 145s 就绪,smoke OK,基线复核 decode c1 54.4 tok/s(基线 53.9,持平)。
本 profile 全件保留(checkout/镜像/权重农场/DFlash2 bf582e4e/profile 脚本),再评估触发条件:
上游补齐共享前缀复用 + benchmark 追平 v110;再测 = 直接激活本 profile(一键)。
上游仍在日更(v1.2.x;1104 配方自身持续进 patch),等其 benchmark 追平或补齐 kept-state
共享复用后再做下一轮评估。**2026-11-07 配方动态**(checkout 已落后:配方现 HEAD 13f2464):
新增引擎 patch 0109 `--learn-conversations`(kept 状态落盘,LEARN_GIB,backport 上游 #1411)、
0110 KV_SHARD(TP=2 KV 分片,对齐 Python 线 0129)、PROMPT_CACHE_MIN_GIB 启动守卫(#16)、
EFFORT_LINE=thinking 默认——**均未触及 0077 类"跨会话共享前缀复用"缺口,无新 benchmark 表**。再测前须先刷新 checkout(02dac38 → 13f2464+)。
**2026-11-11:触发条件之一已落地**——上游 **v1.2.6**(#2699)重构 prompt cache:逐会话最新状态外的冗余
  状态先逐出、准入不再逐出排队请求要恢复的状态、并发 keep 预留空间、**统一内存 CUDA(GB10)的默认预算
  随流窗口后的剩余空间伸缩**;官方口径"8~16 个 agent 同时追加时长会话不再挤爆,follow-up 首字 105s→25.8s
  @16 agents"(实测口径为 Qwen3.8-27B DFlash2)。另有 **GLM TP=2 双 GB10:prefill +13~23%、单流 code
  decode +32%**(decode 窗口 32 行、MTP 链加长)。**但配方仍钉 TF 1.1.9(f350cd3e),未 rebase**——
  新触发条件 = **1104 配方 rebase 到 ≥v1.2.6**(届时刷新 checkout → 激活 → 复跑同口径套件,重点 0077
  与 35k/61k)。

## 互斥注册

- 本 profile 的 active-profile.sh 停止列表:llm_stop_all + jay/MIA 全系 stop.sh + v18/v110 compose-down + 自身 stop-stack.sh。
- v110/v18 及 9 个 TF 系 profile 的停止列表已插入 `20261107-glm53-native-1104/stop-stack.sh`(v110/v18 特殊处理:插在停止块内,非文件尾)。
- 容器名 `glm53-spark`(双 rank 同名,双机),与旧 `glm53-flash-tf` 不同——旧 profile 靠本 profile 的 stop-stack 兜底。

## 证据

- gb10 `~/ablit-eval-20261005/`:`battery-1104.log`、`probe-0077-1104.log`、
  `results-1104-{decode-c1,decode-sampled,decode-35k,cc8-prose,cc4-prose}.json`
  (v110 基线:results-v110-*.json / results-v18-{decode-sampled,decode-35k}.json)
- 构建:`~/1104-prepare.log`;激活:`~/1104-activate.log`;checkout `~/project/glm53-native-1104`(@02dac38)
