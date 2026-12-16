# Profile: 20261002-tf-miaai-tf060(MiaAI 配方 HEAD,TF 0.6.0 引擎)

**状态:生产 ACTIVE(2026-10-02 10:00 激活;**同日 ~22:30 追加补丁 0054 含图前缀复用并重启生效**,
镜像 patches `ae8d1c789b47`→`d1f027303510`,详见下方"0054 追加"节与台账)。**
回滚 = 激活 `20261001-tf-miaai-recipe`(v0.5.0 镜像、旧 overlay、prepared 均原样保留)。

> 2026-10-03:本 profile 的停止列表已加入 MIA14(互斥对偶更新);v1.4 配方已按
> "先备后切"全备于 `execution/llm-profiles/20261003-tf-miaai-v14/`(未激活),
> 切换/回滚关系见该目录 PROFILE.md。

## 0054 追加(2026-10-02 晚,含图会话缓存修复)

- **补丁**:`patches/0054-glm-image-prompt-reuse.patch`(正本本目录;来源 MiaAI
  配方仓库 issue #11 内嵌 diff,报告者实测 + 维护者预审;v1.4 将正式收录)。改
  `families/glm5_next/cuda/multi.py` + `vision/glm.py`:每图内容哈希(62-bit)替换其
  feature-row 占位 token 作为 kept-state 键(`keyed_ids()`),含图请求恢复 resume/保留,
  resume 后仅重编码截点之外的图(`_encode(cut)`)。
- **根因背景**:TF 0.6.0 把含图请求整体排除在前缀缓存外(不读不写,`feed is None`
  三处守卫)——因占位 token id 与图片内容无关,不区分会误复用。上游 docs/vision.md
  记为已知限制;ashhart/TensorFold#220、MiaAI #11 同日均有报告。
- **构建改动**:`scripts/prepare.sh` Dockerfile 两处 pip 加
  `-i https://pypi.tuna.tsinghua.edu.cn/simple`(备份 `prepare.sh.pre-tuna-pip`;
  pypi.org 走代理曾使 av/xgrammar 卡 18min,tuna 后整轮 ~7min)。
- **镜像**:`tensorfold-glm53:v0.6.0` = 本地构建 `sha256:585ae8bf...`,label
  `tf.patches=d1f027303510`(54 patches),双机一致(prepare.sh 自动 save|load)。
  新 hash → 首启内核重编译(~5min,已过)。
- **验证**(2026-10-02 晚,gb10 直连 + portal;脚本本目录 `validate_0054.py`/
  `validate_big.py`):含图原样重发 cached 4032/4042(99.7%)、**61k 含图会话追加轮
  cached 60,992/62,055、30.4s→1.16s**;同文异图(红↔蓝)复用止于图片行前
  (cached=1984=system 块)且答案各自正确——无误命中;文本路径不回退(T2 3968);
  过 litellm 含图两连发 req2 cached=3008;重启后两 rank 日志无 fatal/NCCL/OOM。
- **回滚**:`rm patches/0054-*.patch && PULL=0 ./scripts/prepare.sh`(
  53-patch 层缓存仍在,秒级)→ profile 重启。

## 基线(10:00 激活时)

- 上游配方:github.com/MiaAI-Lab/GLM-5.3-Flash-EXL3-2x-DGX-Sparks-TensorFold @ **92bf731**(v1.3.2)
- 镜像:`tensorfold-glm53:v0.6.0` = GHCR digest
  `sha256:22789f0cb3dc308f0b2ce52a33961b88bd624af1725e91e8aba0a74a671bb969`(label `tf.patches=ae8d1c789b47`,
  53 patches,TensorFold **0.6.0**,Apache-2.0)。双机已就位:gb10(overlay2)/ gb10-2(containerd,按内容比对,
  Id 不同属预期 `7418fc7c81c9`)
- 权重/drafter:锁现网快照(Mia TR3-4bpw @ 024db9f7、DFlash2 @ 7d74cdd),`scripts/local.sh` 与现网一致
  (去掉了 HEAD 已删除的 `IMAGE_LABEL_MATCH`)
- 端口 **8890(与所有 TF 栈互斥)**;新默认随 HEAD:`MULTI_LONE=0`、`CACHE_ENTRIES=32`、`KV_POOL_GIB=12.5`、
  `MAX_TOKENS=32768`、DENSE=q4(未改,与现网同口径)
- overlay(本地改动,正本在本目录 `overlay/`):
  - `http.py`(基底 = v0.6.0 原版,`http.py.orig`):流式 usage 改 OpenAI 标准 `choices:[]` 独立 chunk
    (litellm 记账修复,同 ashhart/TensorFold#216;**0.6.0 未收编该修复,overlay 仍需**)
  - `start.sh.diff`:rank0 docker run 挂载 overlay/http.py(只挂 rank0,rank1 不出 HTTP)
- gb10 部署:`~/project/glm53-miaai-tf-v06`(独立目录,不碰现网 `~/project/glm53-miaai-tf`)
- 激活:`~/project/LLM/profiles/20261002-tf-miaai-tf060/active-profile.sh`(互斥停启 + 8890 校验 +
  ACTIVE 记录;等待上限 90 min,兼容新镜像内核重编译 / prepared 重建)
- 回滚对偶:`20261001-tf-miaai-recipe`(v0.5.0 镜像、旧 overlay、prepared 均原样保留,一键切回)

首启观测项见 `planning/02-working/2026-10-02-tf060-upgrade-prep.md`。
