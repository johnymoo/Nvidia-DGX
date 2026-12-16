# Profile: 20261003-tf-miaai-v15(MiaAI 配方 v1.5,TF 0.6.0 引擎,PARALLEL=8)

**状态:生产 ACTIVE(2026-10-03 晚激活)。** 回滚 = 激活 `20261003-tf-miaai-v14`
(同日 v1.4,已全验证)或 `20261002-tf-miaai-tf060`(v1.3.2+0054,原生产)。
按 AGENTS.md "Recipe Version Rollout (policy 2026-10-03)" 先备后切;v14 当日
先顶班并通过全部验证后,无缝切到 v15。

## 与 v1.4 的差异(对本部署可感知的)

- **PARALLEL=8**(patch `0069-glm-eight-streams`):2 机默认仍 4,local.sh 显式
  开 8。上游宣传 4→8 并发聚合 decode 两机 prose +27%/code +32%,回复字节一致。
  start.sh 自动随之:`TF_GLM_MULTI_WINDOW=64`(>4 请求时验证窗 64 行)、
  `TENSORFOLD_MEMORY_RESERVE_GIB=19.6`(14.5+8 流/64 行自动增长)、
  `TF_ROCE_MAX_KB=1024`。DRY_RUN 已核对。
- 0070 serial-stop(PARALLEL=1 客户端离开即停)对本部署无感(PARALLEL=8)。
- 其余同 v1.4:官方 0054 含图缓存、0063 kept-cap superseded-first、0061/0062
  平滑流式、0060 keep-thinking(默认保留前轮思考,`TF_GLM_CLEAR_THINKING=1`
  回旧渲染)、0057 thinking 别名。

## 本地件

- 镜像 `tensorfold-glm53:v0.6.0-miav15`(a1408dfa,**71 patches = 上游 70 +
  本地 0090**,label `423ee93198b1`,双机一致)。
- **0090-server-stream-usage-chunk.patch(本地,正本本目录 patches/)**:同 v14
  的 0069(流式 usage 独立 `choices:[]` chunk,#216),因上游 v1.5 占用 0069/0070
  编号改号 0090,并基于 v1.5 的 70 补丁基底重新生成(目标区域未变,已回验)。
  引擎仍是 **TF 0.6.0**(v1.5 镜像钉 `v0.6.0-9f73cca659a1`;上游已发 0.6.4,
  配方未跟进)——配方跟进 0.6.3+ 后删 0090。
- `scripts/local.sh`(WORKER/TR3 权重钉/PORT=8890/HF_HUB_OFFLINE/IMAGE tag/
  **PARALLEL=8**);`scripts/prepare-local.diff`(tuna pip + 离线优先,同 v06/v14)。
- 部署目录 `~/project/glm53-miaai-tf-v15`(v14/v06 目录原样保留,一键可回)。
- 互斥:v15 profile 停 JAY/MIA/MIA6/MIA14/MIA15 全部;v06/v14 profile 停止列表
  已反向加入 MIA15。

## 验证记录(2026-10-03,见台账行 tf-miaai-v15)

- v14 顶班期全电池已过(缓存含 61k/特性四项全 PASS,流式间隔优于宣传值);
  v15 复跑核心电池 + 8 并发实测,数字见台账与工作文档
  `planning/02-working/2026-10-01-glm53-tf-abliterated-ab-switch.md`。
- 验证脚本(正本本目录):`validate_0054.py`(含图缓存,A1/A3 断言已按 0054
  admit 语义修正)、`validate_big.py`(61k)、`validate_usage_chunk.py`(0090
  专项)、`validate_v14_features.py`(0060/0057/0061-62 特性)。

## 待办/关注

- 上游 **#43/#44(patch 0071)**:共享 system prompt 恢复时挤掉写入方 kept
  prompt(多 agent 场景直接相关)——PR 未合并,发布后评估跟进。
- 配方跟进 TF 0.6.3+ 后:删 0090,回归一次 usage 记账。
- 专用 checkpoint `GLM-5.3-Flash-EXL3-4bpw-TensorFold@078455ff`(~166GiB)已
  双机就位(head 下载 + CX7 同步完成),并经 miav15 `tensorfold info` 验证可读
  (glm5_next/45 层/exl3 4-bit 全部识别)。**切换 = 一次重启窗口(~5-6min 权重
  加载),无需任何预构建**——EXL3-MCG checkpoint 出厂即物化,引擎侧不存在
  per-checkpoint 的 prepared 产物(**2026-10-03 勘误**:旧说法"prepared 重建
  ~1h"实指权重重新下载/同步场景,已提前完成)。切换步骤:改 local.sh 的
  MODEL_ID/MODEL_REVISION → 激活 → 热身探针(fresh-boot autotune 会让首轮
  偏慢,61k 首跑 3.4s→热身后 1.34s 的教训)→ 精度门禁(量化批次不同,不可
  沿用 TR3 结论)→ 接 portal 流量。
