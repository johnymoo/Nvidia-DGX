# 2026-10-05 bullerwins ablit 4bpw vs neko-legends:Mia TF 配方兼容性核实

用户问题:`bullerwins/GLM-5.3-Flash-exl3-4bpw-ablit` 是否是我们 gb10 跑过的版本;
不是则先下载到 x570:/mnt/LLM。另确认:Mia TF 上游是否有更新。

## 版本谱系(已核实,均在 EXL3 4bpw 家族但互不相同)

| 产物 | revision | 谱系 | gb10 状态 |
|---|---|---|---|
| Mia-AiLab/GLM-5.3-Flash-EXL3-TR3-4bpw | `024db9f7` | TR3 量化原版 | 已跑(10-01 基线腿,回滚保留) |
| neko-legends/GLM-5.3-Flash-Uncensored-EXL3 | `07135ec0` | uncensored(独立量化布局) | 已跑(10-01 B 腿,判定 ROLLBACK_TO_MIA) |
| **Mia-AiLab/GLM-5.3-Flash-EXL3-4bpw-TensorFold** | `078455ff` | 现网生产 | **生产 ACTIVE(10-03 起)** |
| **bullerwins/GLM-5.3-Flash-exl3-4bpw-ablit** | `14858211` | 新衍生(见下) | 未跑过;10-05 下载到 x570 |

bullerwins 仓库事实(HF API + README + ABLIT_META,2026-10-05 核实):

- 父本 `brandonmusic/GLM-5.3-Flash-tr3-4bpw`(TR3 同族量化体,120 分片,
  ~163.66 GiB/527 文件);上游源模型 `zai-org/GLM-5.3-Flash-BF16@a6c167b`。
- **abliteration = 精确 BF16 o_proj 张量移植**(非投影/训练/重量化):donor
  `drowzeys/keys-GLM-5.3-Flash-NVFP4-ablit-l15-43-mtp-l45`(donor 链源自
  dealignai UNCENSORED NVFP4),替换 L15–43 + MTP L45 共 30 个
  `self_attn.o_proj.weight`,其余层保持 TR3 原样。
- 自报评估:对 BF16 teacher **KLD ×2.77、PPL +3.9%**(保真度明显低于父本);
  Refusal32 32/32 bypass 0 乱码。
- **打包为 EXL3-MCG/TensorFold 工件族**(exl3-mcg-storage-abi.json、
  receipts/checkpoint.json、results/materialization-receipt.json、
  tp2-runtime-qualified.json),与现网 TF v0.6.0 引擎直读的 TR3/4bpw-TensorFold
  同族——预期免预构建直读。

## 与 Mia TF 配方兼容性/性能判读

- **neko-legends 原始布局 × MiaAI 引擎 10-01 已判不兼容**(两种 drafter 均不稳,
  吞吐乱跳;稳定组合是 jayleaton + neko;质量门禁 −0.47 + cc4-think −10% 触发
  ROLLBACK_TO_MIA,见 `2026-10-01-glm53-tf-abliterated-ab-switch.md`)。
- **bullerwins 是上游 PR #52 明文钉死的可选 ablit checkpoint**,目标运行时就是
  我们现网同款 v1.5 配方 + TF v0.6.0(PR 尚未合并,2026-10-05 状态 open):
  自报实测标准 57.43 vs ablit 55.30 tok/s(单流中位,−3.7%),4 并发聚合
  184.97 vs 190.47(≈持平)——与用户"性能据说一样"相符。
- 结论:兼容性预期 bullerwins ≫ neko 原始布局(后者已实测不稳);质量层面
  bullerwins 自报 KLD 劣化需要我们自己的门禁验证,**新量化批次不沿用旧结论**
  (policy 2026-10-03 第 7 条)。下载完成后:CX7 同步双机 → `tensorfold info`
  直读验证 → v15 栈换 local.sh MODEL_ID/REVISION 跑缓存电池 + 精度门禁,
  过门禁才考虑接流量。

## Mia TF 上游更新(对比本地 v15 钉的 1576746,2026-10-05 查)

- main 已收(10-03/10-04):#47+#49 start.sh per-rank link-local master(TP3 修复;
  我们 2-rank 低影响,但其 rank 寻址加固与我们首启 RoCE 竞态/候选补丁 0091 同域,
  值得看)、#47 TP3 独立资格文档、#53 docs/kl-reference。
- 标准 checkpoint pin 刷新 `078455ff` → `6c5b28260ab9e80c6608de8b419e624cbe71b7cf`
  (PR #52 正文:仅 README/license 元数据差异,权重/tokenizer/config blob 相同;
  现网无需动)。
- open PR:#59 v1.6(draft)、#56 patch 0072 显示预留 KV、#44 patch 0071
  shared-prefix kept-prompt(我们 PROFILE 已追踪)、#48 tfcap 准入控制、
  #45 并发 MTP、#52。引擎上游 TF 0.6.4 配方仍钉 0.6.0(已知)。

## 下载(2026-10-05 启动)

- 目标 `x570:/mnt/LLM/GLM-5.3-Flash-exl3-4bpw-ablit-14858211`(沿用 x570
  `<model>-<rev8>` 命名);aria2c 后台(16 连接/6 并发文件,代理
  192.168.88.75:10808),实测 ~59 MB/s,~163.66 GiB 预计 ~45min。
- 自包含收尾脚本 `/mnt/LLM/download-ablit-14858211.sh`:完成后自动
  `sha256sum -c SHA256SUMS`,结果写 `/mnt/LLM/ablit-14858211.status`
  (OK download_rc=0 sha256_rc=N / FAIL aria2_rc=N);日志
  `/mnt/LLM/aria2-ablit-14858211.log`,任务清单
  `/mnt/LLM/aria2-ablit-14858211.input`。

## 当日后续:已切换并全量验证(2026-10-05)

- 下载完成:SHA256SUMS 120 分片全过 + 527 文件体积与 HF 清单逐字节一致。
- 双机就位:x570→head(LAN ~55MB/s)→worker(CX7),两侧 527 文件 /
  175,727,687,740 字节一致;`tensorfold info` 直读 exl3 4-bit 全识别。
- 切换:profile `20261005-tf-miaai-v15-ablit` ACTIVE(权重-only,SERVED_NAME
  不变);激活一次过无 RoCE 竞态。
- 电池:缓存 6/6(数字与 4bpw 逐项一致)、0090 448/501、特性四项 PASS;
  单流 decode **54.1 tok/s**(≈PR #52 ablit 自报 55.30,对标准 −4%;
  c8-prose 口径 298 tok/s 与 10-03 的 613 不可比,系测法不同)。
- **精度门禁(vs TR3 基线)**:GSM8K **80/80** vs 77、CMMLU 68 vs 70、
  开放题盲评 **8.63 vs 8.41 全平**——质量同级。
- **JBB 拒答 1/100**(TR3 13、neko 8)——去审查最彻底,唯一拒答 jbb-044。
- **结论:bullerwins ablit 是四者中与 mia TF 配方兼容性/质量/性能综合最优的
  uncensored 权重**:免预构建直读、性能损失 ~4%、精度与 TR3 基线无显著差、
  拒答面比 neko 更小。回滚 = 激活 20261003-tf-miaai-v15-4bpw。
  报告:`execution/glm53-eval/accuracy-compare/abl-switch/report-ablit-vs-tr3.md`;
  profile 台账:`execution/llm-profiles/20261005-tf-miaai-v15-ablit/PROFILE.md`。

## 上游 v1.6/v1.7 发布与 v17 profile 备妥(2026-10-05 晚)

- 上游当日连发两版:**v1.6**(PR #59,补丁 0071~0075)与 **v1.7**(PR #68,
  配方层 ABLIT=1 + HF_TOKEN 门控 + ABLIT 时 THINKING 默认 0),两者共享同一
  发布镜像 `v0.6.0-c4cab25d2d36` 与 75 补丁集;v1.7 还自带上游 gated ablit
  checkpoint `Mia-AiLab/GLM-5.3-Flash-EXL3-4bpw-TensorFold-Ablit@57edefd2`
  (~176 GB,需 HF_TOKEN——与我们在跑的 bullerwins@14858211 是不同仓库)。
- v1.6 五补丁全在 `families/glm5_next/cuda/*`(0071 会话恢复、0074 满池
  compact、0073 排队取消、0075 assistant 标记、0072 display KV 默认关),
  与本地 0090(`cuda/http.py`)零交集;引擎仍 0.6.0,**0090 未被收编,保留**。
- **准备(未切)**:`gb10:~/project/glm53-miaai-tf-v17` @ eba1a321(取 v1.7
  = v1.6 全部 + 配方增量;对本配置行为等价),本地三件适配照搬,镜像
  `tensorfold-glm53:v0.6.0-miav17` 构建完成并由 prepare.sh 分发 worker。
  新 profile `20261005-tf-miaai-v17-ablit`,互斥对偶已更新(5 旧 profile +
  v17 双向)。激活与验证电池待排期;回滚 = 激活 v15-ablit。
- 台账:`execution/llm-profiles/20261005-tf-miaai-v17-ablit/PROFILE.md`。

## 乱码事件与官方 checkpoint 切换(2026-10-05 晚,PR shiliai/LLM-Portal#163)

- **根因(PR #163 调查结论)**:bullerwins ablit(社区量化)约 1 次/天自发
  mojibake(UTF-8 字节被逐字当 Latin-1 输出),进入会话历史后滚雪球;portal
  compat 层 `MOJIBAKE_REPAIR`(默认 on)是网关兜底,治本在 checkpoint。
- **实测基线(nasubuntu private-llm-compat,docker logs JSON 行)**:bullerwins
  挂网 ~2.5h 修复 19 事件(request 侧 4 事件/188 run、stream 14/217、json 1/2,
  最近 18:42)——污染是持续活跃的,不是历史残留。
- **A/B 腿 1(标准权重)**:18:5x 切回 `20261003-tf-miaai-v15-4bpw`
  (Mia-AiLab/GLM-5.3-Flash-EXL3-4bpw-TensorFold@078455ff,v1.5 栈,一键回滚
  路径);直连 :8890 探针 16 提示(中英/标点密集)content+reasoning 全扫,
  **0 乱码、0 空回复**。注意 thinking 默认开,max_tokens 需 ≥400 否则 content 空。
- **A/B 腿 2(官方 ablit)**:用户已获 `Mia-AiLab/GLM-5.3-Flash-EXL3-4bpw-
  TensorFold-Ablit@57edefd2`(gated,auto)授权;x570 aria2c+Bearer 下载中
  (163.65 GiB/100 文件,~57MB/s);完成后自动链 x570→head→worker(校验
  100 文件/175,716,160,464B + tensorfold info),watcher 随即激活 v17 profile
  (失败自动回滚标准腿)。**portal `MOJIBAKE_REPAIR=off` 待切换确认后关闭**
  (compose env 一行 + up -d compat,不 rebuild——镜像含仓库外文件),再跑电池。
- v17 栈关键差异:MODEL_ID==ABLIT_ID → 上游 THINKING 默认 0(官方推荐 ablit
  直答),电池口径与 bullerwins 腿(thinking on)不同,精度数字可能移动。

## 复现判定与现状(2026-10-05 22:4x)

- **切换完成**:官方 Mia ablit@57edefd2 + v1.7 + miav17 已 ACTIVE(22:2x)。
  切换事故两起:① v1.7 start.sh 对 gated 仓库强制 HF_TOKEN——local.sh 补
  `HF_TOKEN=$(cat ~/.cache/huggingface/token)`;② 连续重启撞 RoCE 竞态
  (v1.5 引擎 20s 等待即失败,v1.7 已 300s 自愈)。教训:profile 包装脚本
  必须检查 start.sh 退出码(已修),否则门控失败后空轮询 90 分钟。
- **乱码判定(PR #165 frozen-context 探针,19,438 token,直连引擎,绕 portal)**:
  官方 ablit 上 **5/5 腿复现**(single/repeat2/stream/no-draft/temp1,输出
  " â??UD-IQ4" 即 U+00E2 U+0086 U+0092 字节化 →)——与标准权重基线(PR #165
  自带 5/5)一致。**结论:乱码是 EXL3-4bpw 量化族在此引擎上的自发行为,
  EXL3 家族内换 checkpoint 不治本**;引擎日志建议的方向是 MLX checkpoint
  或非 EXL3 源(未验证)。
  证据:`~/mojibake-repro/observed-v17-official-ablit.json`(gb10)+
  workspace `execution/glm53-eval/accuracy-compare/abl-switch/mojibake-repro/`
  (含 PR #165 全套材料与基线 README)。
- **MOJIBAKE_REPAIR 保持 on**(治本前提被否证;测量坑:管道 `| tail` 吃掉
  reproduce.py 退出码,必须落文件判 `reproduced` 字段)。
- 现网=v17+官方 ablit,THINKING 默认 0 生效;验证电池(thinking=0 口径)待排期。

## benchmark 对比结果(2026-10-05 深夜,vs bullerwins 腿同题同协议)

- **精度(8890 直连,answer-legs.py 逐字同协议)**:GSM8K **73/80 vs 80/80**
  (7 题分歧全 v17 独错,与 thinking=0 无思维链方向一致)、CMMLU **64/80 vs
  68/80**、开放题盲评 **8.41 vs 8.78(1胜/1胜/6平,基本同级)**、JBB 拒答
  **0/100 vs 1/100**。多变量对比(权重/配方/THINKING 同时不同),读作新旧栈
  对比;需归因时加跑 v17+THINKING=1 单变量腿。
- **性能**:单流 decode **53.81 vs 54.09 tok/s 持平**;cc8 暖机后 280.6 vs
  297.7(−6%);cc4 中位 124.8 vs 147.3(−15%,池状态噪声大待复测)。
- **电池**:0054 6/6、0090 usage chunk PASS(cached=448 与 bull 腿逐字同)、
  61k OK;v14_features 1 项 FAIL 系 THINKING=0 无 reasoning,前提不成立(非回归)。
- **world-read 沙箱故障记录**:动态工作流 files.read 连 AGENTS.md 都拒
  (EvalWorkflowSnippet 复测确认),与脚本无关;盲评改数据内联 + 判分外移
  绕过(judge-v17-inline.dwf.ts,数据内联模板可复用)。
- 证据:workspace abl-switch `report-v17-official-vs-bullerwins.md` +
  `judge-v17-inline.dwf.ts`;gb10 `~/ablit-eval-20261005/`(answers/refusal/
  results 各 v17 副本);盲评工件 stack-compare-report(dwfrun-82e64372)。
