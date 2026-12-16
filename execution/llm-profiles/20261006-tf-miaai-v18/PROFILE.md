# Profile: 20261006-tf-miaai-v18(已上线,compose 启动)

## 定位

MiaAI TF 配方 **v1.8**(release commit `33b50fd`,2026-10-06)+ 本地 0090,
镜像 `tensorfold-glm53:v0.6.0-miav18`(sha256:19ef9553…,tf.patches=e7ffa71d01ac),
权重不变:官方 gated ablit `Mia-AiLab/GLM-5.3-Flash-EXL3-4bpw-TensorFold-Ablit@57edefd2`。

**升级动机**:v1.7 之后上游发了 v1.7.1 + v1.8(22 commits):

- **0077(v1.7.1)修 #75**:kept cap(32)满后,agent 新一轮不再重读整个
  system prompt(上游实测 42-49k prompt 首 token 14s→40s、16 轮 15 冷)。
  v17 挂网跑久必入坑,本 profile 自带 `probe_0077_keptcap.py` 探针验证。
- **0078(v1.8)修 `_take_over` OOM**:长会话后来无共享前缀新会话,双卡
  `NV_ERR_NO_MEMORY`(reserved +14.8→+1.4 GiB;上游 ashhart/TensorFold#421 同源)。
- 0079 图片缓存(每图读一次,LRU 8 canvas/384MB)、0080 引用媒体标记不误判 400、
  0081 满载统一 429+Retry-After、0082 `TF_GLM_MAX_QUEUED` 准入上限(默认不启用)、
  0083 客户端断开立即释放 lane。

## 启动机制变化:docker compose(不再用上游 start.sh)

本 profile 起第一次**不经过上游 start.sh/stop.sh**,改用自有 compose 编排
(profile 目录 `compose/`),值全部固化自现网 v17 容器实测(`docker inspect`)+ v1.8
config.sh 在 PARALLEL=8 下的渲染,已与容器实际 env 逐项 diff 一致:

| 文件 | 作用 |
|---|---|
| `compose/compose.head.yml` | rank0(head,服 :8890);`gpus all/ipc host/network host/shm 16g//dev/infiniband/IPC_LOCK/memlock -1/stack 67108864` |
| `compose/compose.worker.yml` | rank1(worker,先于 rank0 启动,经 `DOCKER_HOST=ssh://admin@192.168.88.198` 下发) |
| `compose/tf-rank.env` | 双 rank 共用 env(NCCL RoCE 单轨 `rocep1s0f0`/GID 3/4ch + 全套 TF_GLM_*) |
| `compose/compose-split0.yml` | SPLIT=0 重试 override(#36) |
| `compose-up.sh` | 预检(镜像/快照双机/端口)→ worker→head → 就绪等待(1800s)→ SPLIT 重试(#36:原样一次→SPLIT=0)→ refit(窗口不符自动降)→ smoke |
| `compose-down.sh` | 存双机日志(gz,keep 10)→ compose down → 兜底 `docker rm -f glm53-flash-tf`;旧 profile 互斥停止列表也调它 |

- `container_name: glm53-flash-tf` 与上游同名 ⇒ 老 profile 的 stop.sh 兜底也能停它。
- KERNEL_DIR(`/cache` 内核缓存)由 compose-up.sh 现取镜像 `tf.patches` label
  (`e7ffa71d01ac`),换镜像即新缓存目录,与上游语义一致。
- 上游 start/stop 仅保留作参考:`upstream-ref/`(start.sh/config.sh/nodes.sh 副本);
  v18 checkout `gb10:~/project/glm53-miaai-tf-v18` 仍用其 `scripts/prepare.sh`
  (构建镜像 + 权重校验,非启动)。

## 本地适配(与 v17 相同三件套)

- `~/project/glm53-miaai-tf-v18/scripts/prepare.sh`:tsinghua pip index + 离线优先
  (pinned snapshot 在本地缓存即跳过 Hub)
- `patches/0090-server-stream-usage-chunk.patch`:litellm 流式 usage chunk;
  0077-0083 均不碰 `cuda/http.py`,无冲突;引擎仍 0.6.0,继续保留
- `scripts/local.sh`:MODEL_ID/REVISION=官方 ablit@57edefd2 + `IMAGE=miav18` +
  PARALLEL=8 + HF_TOKEN(gated;仅 prepare 下载用)

## 互斥注册(对偶已更新)

- v18 的 active-profile.sh 停止列表:jay/TF 全系 stop.sh + 自身 compose-down。
- **20 个旧 profile(gb10 `~/project/LLM/profiles/*/active-profile.sh`)已插入**
  `bash "$HOME/project/LLM/profiles/20261006-tf-miaai-v18/compose-down.sh" …`;
  工作区副本同步 14 个。

## 验证电池(2026-10-06,THINKING=0 口径,vs v17 同口径)

| 项 | v18 | v17 | 结论 |
|---|---|---|---|
| 0054 特性 | 5/6;A3"FAIL" | 6/6 | A3 为 **0079 预期行为变化**(红色图片命中 canvas 缓存:0.12s/cached=4032 vs v17 2.24s/重填;输出正确 Red)——非回归,断言语义过时 |
| 0090 usage chunk | PASS(cached=448) | PASS(同) | 一致 |
| v14_features | P2 FAIL(THINKING=0 无 reasoning,前提不成立) | 同款 FAIL | 已知非回归;P1/P3/P4/P5 PASS |
| 61k 大 prompt | B1 冷 29.97s → B2 1.03s → B3 0.31s | 冷 31.4s | PASS,略优 |
| **0077 kept-cap 探针** | 新会话 TTFT 0.29s vs 冷 0.93s(ratio 0.31)PASS | (v17 会重读) | **升级核心收益确认** |
| decode c1 | 54.29 tok/s | 53.8 | 持平 +0.9% |
| cc8 prose(暖) | 284.2 agg tok/s | 280.6 | +1.3% |
| cc4 prose | 140.8 agg | 中位 124.8 | +13%(v17 时记录池噪声,本次最好) |

- 启动本身:compose 起 284s 就绪,**SPLIT=1 首连竞态未触发**(无重试);smoke OK。
- 证据(gb10 `~/ablit-eval-20261005/`):`battery-v18.log`、`probe-0077-v18.log`、
  `results-v18-{decode-c1,cc8-prose,cc4-prose}.json`。

## 已知差异 / 待观察

- 0079 图片缓存使"同图复用"路径显著变快;`_PICTURE_CACHE_MB=384`/`_PICTURE_CANVASES=8`
  默认,主机内存仅占;`TENSORFOLD_GLM_PICTURE_CACHE=0` 可还原旧行为。
- 0082 `TF_GLM_MAX_QUEUED` 未设(排队语义与现网一致);需要满载拒绝时再开。
- 乱码问题(EXL3-4bpw 自发字节化)上游此批未涉及,`MOJIBAKE_REPAIR` 保持 on 不变。

## 切换与回滚

- 切换:`bash ~/project/LLM/profiles/20261006-tf-miaai-v18/active-profile.sh`
- 回滚(v1.7,上游 start.sh 路径原样保留):
  `bash ~/project/LLM/profiles/20261005-tf-miaai-v17-ablit/active-profile.sh`
- 回滚(标准权重/乱码安全腿):`bash ~/project/LLM/profiles/20261003-tf-miaai-v15-4bpw/active-profile.sh`
- 全部旧镜像/权重/profile/checkout 原样保留,回滚零下载零构建。
