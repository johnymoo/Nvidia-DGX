# Profile: 20261005-tf-miaai-v17-ablit(权重/配方已备,待切换)

## 定位

MiaAI TF 配方 **v1.7**(release commit `eba1a321`,2026-10-05)+ 本地 0090,
镜像 `tensorfold-glm53:v0.6.0-miav17`,权重切**官方 gated ablit checkpoint**

`Mia-AiLab/GLM-5.3-Flash-EXL3-4bpw-TensorFold-Ablit@57edefd2`

(HF_TOKEN 门控仓库,用户已获授权;x570 预置下载 163.65 GiB/100 文件,
自动链 x570→head→worker 已挂,`tensorfold info` 校验通过后切换)。

**动机(乱码治本)**:PR shiliai/LLM-Portal#163 根因定位——现网社区量化
checkpoint(bullerwins ablit)约 1 次/天自发 mojibake(UTF-8 字节被逐字当
Latin-1 输出),进入会话历史后滚雪球;compat 层 `MOJIBAKE_REPAIR` 只是网关
兜底。实测基线:bullerwins 挂网 ~2.5h 内 compat 修复 19 事件(request 侧
改写 188 run);切回标准 4bpw-TensorFold 后直连探针 16/16 干净。
本次 = 官方 checkpoint(上游自己 abliterate 的 TensorFold 工件)+ v1.7 配方,
切换时 portal 侧 `MOJIBAKE_REPAIR=off`(验证治本,不再兜底)。

**THINKING 行为**:MODEL_ID == ABLIT_ID,上游 v1.7 对 ablit 权重 THINKING
默认 **0**(官方推荐直答)。与 10-05 bullerwins 电池(thinking on)口径不同,
精度门禁数字可能移动——按上游口径验证;如需 thinking on 设 `THINKING=1`。

## v1.6/v1.7 补丁(75 上游 + 0090 本地)

v1.6(PR #59)与 v1.7(PR #68)共享镜像 `v0.6.0-c4cab25d2d36` 与补丁集;
v1.7 仅配方层增量(ABLIT=1/HF_TOKEN 门控/THINKING 默认)。

| 补丁 | 修复 | 上游实测 |
|---|---|---|
| 0071 shared-prefix-copy (#43) | 多会话同 system prompt 互相抢占 resume extent | 33k token 回合恢复 5%→99%,TTFT 16.5s→1.0s |
| 0074 compact-before-evict (#61) | 双长会话满池互踢 kept prompt | 对方回合 resume 0%→100%(15.8s→0.6s) |
| 0073 queued-cancellation (#51) | 排队请求客户端离开仍占队 | 离开即弃,0.11-0.21s 确认 |
| 0075 assistant-ends (#60) | 高 reasoning effort 回复泄漏 `<\|assistant\|>` | 修复,`TF_GLM_ASSISTANT_ENDS=0` 可还原 |
| TF_ROCE_WAIT_S 300 (#54) | 长 prompt RoCE all-gather 误杀双机 | 20s→300s |
| SPLIT retry (#36) | SPLIT=1 首 NCCL 连接 ~50% 失败 | 自动重试一次,再退 SPLIT=0 |
| 0072 DISPLAY_KV_MIB | headless 显示预留入 KV 池(默认关) | +276,480 token/boot;需 modeset=1(本机 modeset=0,不可用) |

本地 0090(litellm 流式 usage chunk)上游引擎 0.6.0 仍未收编,**保留**;
0071~0075 全在 `families/glm5_next/cuda/*`,与 `cuda/http.py` 零交集。

## 本地适配

- `patches/0090-server-stream-usage-chunk.patch`(同 v15)
- `scripts/prepare.sh`:tsinghua pip index + pinned snapshot 离线优先(同 v15)
- `scripts/local.sh`:MODEL_ID/REVISION=官方 Mia ablit@57edefd2 +
  `IMAGE=tensorfold-glm53:v0.6.0-miav17`(独立 tag,miav15 保留作回滚)

## 状态(2026-10-05 晚,已切换)

- [x] 并行 checkout `gb10:~/project/glm53-miaai-tf-v17` @ eba1a321(76 补丁)
- [x] 镜像 `tensorfold-glm53:v0.6.0-miav17` 构建 + worker 分发(prepare.sh)
- [x] 互斥对偶更新(5 旧 profile + v17 双向,gb10 + workspace)
- [x] 官方权重下载(x570,101 文件,sha256 89/89 过)+ 自动链 x570→head→worker
      逐字节校验(100 文件/175,716,160,464 B 双侧一致)+ tensorfold info 直读
- [x] **切换完成 22:2x**:ACTIVE = 20261005-tf-miaai-v17-ablit,
      官方 Mia ablit@57edefd2 + v1.7 + miav17,THINKING 默认 0 生效(chat 探针
      reasoning 空直答正常)。切换事故两起均已修:① v1.7 start.sh 对 gated
      仓库强制 HF_TOKEN(local.sh 补 `HF_TOKEN=$(cat ~/.cache/huggingface/token)`);
      ② 连续重启撞 v1.5 已知 RoCE 竞态(v1.7 引擎等待 300s 自愈)。教训:
      profile 包装脚本必须检查 start.sh 退出码(已修),否则门控失败后空轮询 90min。
- [x] **乱码复现判定(PR #165 frozen-context 探针,直连引擎)**:
      **官方 ablit 权重上 5/5 腿全部复现**(single/repeat2/stream/no-draft/temp1,
      输出 " â??UD-IQ4" = U+00E2 U+0086 U+0092 字节化 →;证据
      `~/mojibake-repro/observed-v17-official-ablit.json`,workspace
      `execution/glm53-eval/accuracy-compare/abl-switch/mojibake-repro/`)。
      与标准权重基线(PR #165: 5/5)一致 → **乱码是 EXL3-4bpw 量化族在此引擎上
      的自发行为,换 checkpoint 不治本**(引擎日志建议 MLX 或非 EXL3 源)。
- [x] **MOJIBAKE_REPAIR 保持 on**(治本前提被复现否证,关掉会暴露裸乱码;
      bullerwins 时代基线 2.5h 修复 19 事件仍在演进,待官方权重挂网观察频率)
- [x] **验证电池 + 对比基准(2026-10-05 晚,THINKING=0 口径,vs bullerwins 腿)**:
  - 特性电池:0054 6/6 PASS、0090 usage chunk PASS(cached=448 与 bull 腿逐字同)、
    61k OK(B1 冷 31.4s→B2/B3 缓存 ~3s);v14_features 1 项 FAIL 系 THINKING=0
    下无 reasoning,"保留 reasoning"检查前提不成立(非回归,已记录)。
  - 精度(同 answer-legs.py 同题直连):GSM8K **73/80 vs bull 80/80**(7 题分歧
    全 v17 独错,与 thinking=0 无思维链一致)、CMMLU **64/80 vs 68/80**、
    开放题盲评 vs JBB 拒答 **0/100 vs 1/100**。多变量对比(权重/配方/THINKING
    同时不同),读作新旧栈对比;若需归因可加跑 v17+THINKING=1 腿。
  - 性能:单流 decode **53.8 vs 54.1 tok/s 持平**;cc8 prose 暖机后聚合
    280.6 vs 297.7 tok/s(−6%,首跑冷 60.3 系冷启动);cc4 聚合中位 −15%
    (池状态噪声大,待复测)。
  - 证据:`~/ablit-eval-20261005/{answers,refusal}-*-v17-official.json`、
    `results-v17-*.json`(gb10);workspace abl-switch 同名副本 +
    `report-v17-official-vs-bullerwins.md`(盲评报告)。

## 切换与回滚

- 切换:`bash ~/project/LLM/profiles/20261005-tf-miaai-v17-ablit/active-profile.sh`
- 回滚(标准权重,乱码安全):`bash ~/project/LLM/profiles/20261003-tf-miaai-v15-4bpw/active-profile.sh`
- 回滚(bullerwins):`bash ~/project/LLM/profiles/20261005-tf-miaai-v15-ablit/active-profile.sh`
- 全部旧镜像/权重/profile 原样保留,回滚零下载零构建
