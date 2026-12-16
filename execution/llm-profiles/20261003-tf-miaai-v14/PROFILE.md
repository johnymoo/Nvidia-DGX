# Profile: 20261003-tf-miaai-v14(MiaAI 配方 v1.4,TF 0.6.0 引擎)

**状态:同日两代——2026-10-03 晚先激活(全电池验证通过,生产顶班 ~40min),随即被
`20261003-tf-miaai-v15`(PARALLEL=8)无缝接替;profile/镜像原样保留为一键回滚点。**
原 prepared 记录见下方;回滚链 = v15 → 本 profile(v1.4)→ `20261002-tf-miaai-tf060`(v1.3.2+0054)。

## 验证记录(2026-10-03 晚,gb10 直连;脚本本目录)

- **缓存电池**(官方 0054 收编版,`validate_0054.py`/`validate_big.py`):T2 文本
  warm cached 3968/4020;V2 同图重发 4032/4042(99.7%);V3 追加轮 4032;
  **B1-B3 61k 会话:冷 31.9s → 追加 1.19s(cached 60,992/62,055)→ 重发 0.45s
  (62,016)**,与 v06 本地 0054 数字一致或更优。A1/A3 的 1984(system 块)为
  0054 admit 语义的预期行为(异图 key 不同→清理对方深部 kept 状态,答案各自
  正确)——断言已按此修正。
- **特性四项**(`validate_v14_features.py`):0069 流式 usage 独立 `choices:[]`
  chunk 存在且 replay cached_tokens=448/501(501-token prompt,64-token grid 截断
  属预期);0060 keep-thinking keep=68 vs clear=41(+27 tokens 保留);0057
  thinking 别名生效(disabled 时 pt 24<30 且无 reasoning);0061/0062 平滑流式:
  4 路并发间隔 p50 11ms(宣传 40,旧版 107)、25k+ fill 干扰下 max 82ms
  (宣传 230,旧版 818)——**两项优于宣传值**。

## prepared(2026-10-03 全备,原记录)

## 就位内容(2026-10-03)

- 上游配方:github.com/MiaAI-Lab/GLM-5.3-Flash-EXL3-2x-DGX-Sparks-TensorFold
  @ **6b90d56**(v1.4 发布点,#40 合并;上游无 tag 用 commit)。**未跟** #41
  (drop TR3 pin,属 v1.5-unreleased)。
- v1.4 要点(CHANGELOG):官方收编 0054 含图前缀复用(#11/#37 关闭);0063
  kept-cap 淘汰改超eded-first(工具循环不再挤掉别会话状态);0061/0062 平滑并发
  流式(默认开);0060 保留前轮思考(**默认行为变化**,重放 85k→16k tokens,
  `TF_GLM_CLEAR_THINKING=1` 回退旧渲染,DRY_RUN 确认现默认 =0 即保留);
  0057 thinking 别名;#36 split 早连;#29 rank checks/watchdog;DRY_RUN。
- 镜像:`tensorfold-glm53:v0.6.0-miav14`(独立 tag,不覆盖 tf060 的
  `v0.6.0`),本地构建 sha256 f1aa1d8c01d9,**69 patches = 上游 68 + 本地
  0069**,patches label `cf988d9c84bf`。双机已同步(prepare.sh 内容比对确认)。
  首启内核重编译 ~5min(cache 目录按镜像 hash 隔离:`~/.cache/tensorfold-glm53/cf988d9c84bf`)。
- **0069-server-stream-usage-chunk.patch(本地)**:流式 usage 独立 `choices:[]`
  chunk(litellm 记账,ashhart/TensorFold#216)。**替代 v06 的运行时 overlay**:
  v1.4 有 5 个补丁(0036/0037/0044/0050/0059)同改 `tensorfold/cuda/http.py`,
  整文件挂载会静默回退它们,故转为构建期补丁(与 v0.6.0+68 补丁基底 diff 生成,
  已回验可应用)。上游 0.6.3 已收编同修复——配方引擎升到 0.6.3 后删 0069。
- 本地化(正本本目录):`scripts/local.sh`(WORKER/FABRIC_PEER/权重
  TR3-4bpw@024db9f7/DFlash2@7d74cdd/PORT=8890/HF_HUB_OFFLINE/IMAGE tag);
  `scripts/prepare-local.diff`(tuna pip + 离线优先短路,同 v06)。start.sh
  用上游原版(0069 构建期生效,无需 overlay 挂载)。
- v14 部署目录:`~/project/glm53-miaai-tf-v06`(旧,不动)/
  `~/project/glm53-miaai-tf-v14`(新)。DRY_RUN=1 ./start.sh 已验证:双 rank
  命令、RoCE 链路 192.168.192.x、TR3 快照、8890 全部正确解析。
- 互斥:v14 profile 停全部栈(MIA/MIA6/MIA14/JAY);v06 profile 已反向加入
  MIA14 stop。

## 激活时待办(未验证项)

1. `bash ~/project/LLM/profiles/20261003-tf-miaai-v14/active-profile.sh`
   (窗口 ~5-6min:停旧栈 + 新镜像内核重编译)。
2. 跑验证电池(本目录 `validate_0054.py`/`validate_big.py`,对 :8890):
   含图原样重发/61k 追加轮命中、红↔蓝反例、文本路径;**外加 0069 专项**:
   portal 直连流式两连发看 litellm `cached_tokens` 记账。
3. **行为变化告知**:0060 keep-thinking 生效后,portal 现有会话首轮全 miss
   (渲染变化),token 计数普遍下降(重放消失);需要旧行为时设
   `TF_GLM_CLEAR_THINKING=1` 重启。
4. 平滑流式(0061/0062)默认开,如需旧行为 `STREAM_SMOOTH=0`/`FILL_BUDGET_MS=0`。

## 权重选项:专用 checkpoint(2026-10-03 下载中)

v1.4 配方专用模型 `Mia-AiLab/GLM-5.3-Flash-EXL3-4bpw-TensorFold`
(revision `078455ffe6472f9a52fbc1139f58b9db2881b25c`,~166GiB)经 88.75 代理
下载至 head `~/.cache/huggingface/hub/`,完成后自动 CX7 fabric 同步 worker
(`/tmp/v14-ckpt-{download,sync}.log`,`v14-ckpt-sync.done` 标记)。
**默认仍服务 TR3-4bpw(local.sh 锁定)**;切专用模型需改 local.sh 的
MODEL_ID/MODEL_REVISION 并重跑 prepare + 全套验证(exactness/精度门禁)。
**勘误(2026-10-03 晚):不存在"首次服务重建 prepared ~1h"**——EXL3-MCG
checkpoint 出厂即物化(`materialization-receipt.json` complete:true;新
4bpw checkpoint 无独立 receipt 但 `tensorfold info` 直接读通),引擎侧没有
per-checkpoint 预构建产物;切换成本 = 一次重启窗口(权重已提前下载+fabric
同步即算就绪),激活后先跑热身探针再接流量。
