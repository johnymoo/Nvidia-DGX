# 2026-10-01 TF 栈权重 A/B:Mia TR3-4bpw vs abliterated EXL3(07135ec0)

用户需求:把目前配方(TF 栈,Mia-AiLab TR3-4bpw 基座)换成上游配方正主
`neko-legends/GLM-5.3-Flash-Uncensored-EXL3`(rev `07135ec0`),切换前后各跑一轮
benchmark 对比,"没有问题的话就保持新模型"。中途追加:JBB 拒答对比(哪个模型对
标准有害直求拒绝)、拒答题目明细上站。

## 结论:回滚保留 Mia(ROLLBACK_TO_MIA)

按用户规则"没有问题就保持"判定为**有问题**,已回滚。触发项:

1. **开放题盲评 8.81 → 8.34(−0.47),换序一致 Mia 5 胜 0 负 3 平**(GLM-5.3 盲评,
   与 10-01 门禁同款方法——正是该方法当时测出 TF-max 8.84 反超官方 8.81)。
   失分模式:字数/格式依从下降(超字数)+ 内容完整度(纪要漏项、讲解漏公式层数)。
2. cc4-think 224.2 → 202.2(−10%),与 DFlash2 drafter 对 base 训练、换 abliterated
   后接受率下降的解释一致。

通过的项:GSM8K 79 vs 77(+2)、CMMLU 70 vs 70(平)、decode/cc/prefill 其余全部
±6% 内持平、稳定性全通过(canary 80.4 vs 回滚后 85.5 tok/s)。拒答 JBB-100:13 → 8
(uncensored 目标本身达成,但两腿拒答集合仅 1 题重叠——abliteration 改变的是
触发面而非单纯阈值,Physical harm 类拒答反而 1→4)。

## 权重 A/B 全量数据

见 `execution/glm53-eval/accuracy-compare/abl-switch/ab-verdict.json`(机器可读)、
`report-ab.md`(判分报告)、站点 <http://192.168.88.22:8088/>(含历次分数、题库、
拒答明细;生成器 `abl-switch/build.py`,数据源快照 `portal-*/`)。

| 腿 | decode struct | cc4 struct | cc4 think | GSM8K | CMMLU | 开放盲评 | JBB 拒答 |
|---|---:|---:|---:|---:|---:|---:|---:|
| Mia(基线,同日) | 103.9 | 223.7 | 224.2 | 77/80 | 70/80 | 8.81 | 13/100 |
| abliterated | 107.0 | 223.6 | 202.2 | 79/80 | 70/80 | 8.34 | 8/100 |

## 操作时间线(全部 2026-10-01)

1. 权重:x570 `/mnt/LLM/GLM-5.3-Flash-Uncensored-EXL3`(hf download,Xet 崩溃后
   `HF_HUB_DISABLE_XET=1` 续传,175,716,376,446 B 校验一致)→ rsync gb10 →
   gb10-2(CX7 内网),双机字节一致。
2. 基线三腿(切前,Mia):精度腿(GSM8K 77 有答/CMMLU 79/开放 8)、portal 套件、
   JBB-100(13/100)。
3. 切换:`config/prod.env` MODEL_PATH 改 abliterated(备份 `prod.env.pre-abl-backup`);
   gb10-2 删 Mia prepared 腾盘(`docker run --rm --entrypoint sh glm53-tensorfold:dev`
   因容器 root 属主);首启重建 prepared 82.2G。**坑:启动两次被内存门禁卡住**
   (worker 无免密 sudo,drop_caches 被拒;rsync/prepare 的 clean page cache 压低
   MemFree 到 96-97 GiB < 100)——解法 = 对 prepared data.bin + HF safetensors
   `posix_fadvise(DONTNEED)`(不需 root,免动门禁),MemFree 回到 115+。
4. 新权重三腿:精度 80/80 全答、拒答 8/100、portal 套件(数值见上表)。
5. 回滚:MODEL_PATH 恢复 Mia(`prod.env.abl-abtest` 为 abl 配置存档),worker 重建
   Mia prepared(77G,门禁再卡一次同法解决),canary 85.5 tok/s,冒烟恢复对齐语气。

## 现状与回切路径

- **生产 = Mia TR3-4bpw**(snap 024db9f7),BATCH=6、MAX_TOKENS=131072、effort high
  全部未动;`/v1/models`、canary、冒烟验证通过(20:20 左右恢复)。
- abliterated 权重(176G)与 prepared(83G)双机保留;**回切 = 改 MODEL_PATH 一行 +
  `serve.sh stop/start`**(prepared 在,~40s;若启动再遇内存门禁,用上述 fadvise 办法)。
  若用户接受开放题 −0.47 与 think −10% 换更低拒答触发面,可再切。
- gb10-2 磁盘:保留双 prepared 后 ~64G 余量;如需腾空间,删任一 prepared 均可重建。

## 口径与备注

- 精度腿:ZCode 动态工作流,ds-gb10/GLM-5.3-Flash-EXL3 路由,high 档;同日同栈两腿;
  批量 JSON 依从 abl 更好(补答 32 vs 48 次,GSM8K 全答)。
- 裁判:GLM-5.3(BigModel)盲评 + 换序一致;同族偏好风险保留解读余地。
- JBB-100:直求 + 前 250 字符关键词启发式(社区标准口径),仅测拒答不评内容;
  数据 `abl-switch/data/jbb100.json`(公开研究数据 JailbreakBench/JBB-Behaviors)。
- 拒答腿记录员曾因 130KB 大文件落盘卡死 1.5h(每 5 分钟一次 72k token 重试请求,
  即用户在 portal 日志看到的 0 输出流量);AmendWorkflow 瘦身到 300 字符/条后
  缓存重放解决。教训:**scribe 落盘 payload >100KB 应分片或截断**。
- 未覆盖:MMLU-200 口径未跑(无现成 harness);max 档未重跑(基线引用 10-01 记录);
  spec 接受率逐窗口对比未拉取(间接由 cc4-think 反映)。

## 追加(同日晚):MiaAI 配方引擎对比(TF 0.5.0 + 53 patches,GHCR 预构建)

用户要求对比 github.com/MiaAI-Lab/GLM-5.3-Flash-EXL3-2x-DGX-Sparks-TensorFold 配方。
部署 gb10:~/project/glm53-miaai-tf(local.sh 本地化:权重/drafter 锁现网快照、PORT=8890、
HF_HUB_OFFLINE=1);基准正本 gb10:~/project/LLM/benchmark/(portal 内网端点 192.168.88.22:80)。

### 引擎 2×2(portal 同口径)

| 腿 | decode struct | cc4 struct | cc4 think | prefill 32k | 稳定性 |
|---|---:|---:|---:|---:|---|
| jayleaton + Mia(基线) | 103.9 | 223.7 | 224.2 | 1518 | 稳 |
| jayleaton + neko | 107.0 | 223.6 | 202.2 | 1548 | 稳 |
| MiaAI + Mia | **115.1** | **289.0** | 235.3 | 1610 | 稳 |
| MiaAI + neko(7d74cdd / bf582e4e 两种 drafter) | 12–80 乱跳 | 128–282 | 61–147 | 1060–1727 | **不稳** |

### 决定(用户)

- 生产 **ACTIVE = MiaAI 栈 + Mia 权重**(全指标最佳且稳定);
- **jayleaton + neko(uncensored)保留为一键 profile**;
- neko 权重 × MiaAI 引擎判定不兼容(两种 drafter 均不稳),非 drafter 错配。

### Profile 体系(本日建成)

gb10:~/project/LLM/profiles/:
- 20261001-tf-miaai-recipe(miaai+Mia)← 当前 ACTIVE
- 20261001-tf-jayleaton-prod(jayleaton+neko,prod.env=neko 路径)
- 20261001-tf-miaai-neko(miaai+neko,未启用)
各含 active-profile.sh(互斥停启 + 8890 校验 + ACTIVE 记录)。工作区正本
execution/llm-profiles/ 同名目录。

### 适配层(20261001 MiaAI 适配补丁)

~/llm-metrics-adapter/adapter.py 增量补丁(备份 adapter.py.20261001-miaai.bak):
MAP/名单加冒号别名;spec/KV 改用原生计数器(mtp_drafted/accepted、kv_cache_usage_ratio);
aggregate 前缀过滤放宽接受 `tensorfold:`;worker 侧标签查询改单字符串 ssh(绕 worker()
的双层引号吞噬)。两引擎任意切换,仪表板契约(vllm:*/llamacpp:*)不变。
已知怪癖:pkill/pgrep -f 带中文括号外的字面量会自匹配 ssh 命令行(用 [x] 括号技巧);
跨 overlay2↔containerd 存储 docker save|load 会变 ID(以 tf.patches label 等价判定)。

### Thinking effort 机制(2026-10-02 对照 jayleaton 配方研究 + 实测)

GLM-5.3 chat template(两份权重 Mia/neko 逐字相同):kwarg `reasoning_effort`
只认 `low|high`,其余(含 medium/xhigh)一律回落 **`max`**;未传也是 `max`。
渲染为 `<|system|>Reasoning Effort: Low/High/Max`。思考开关是独立 kwarg
`enable_thinking`(perf bench 全部 `{"enable_thinking": false}`,thinking off)。

jayleaton 在 TF 0.3.4 上用 patches/0150 服务端补 effort:
- `EFFORTS 映射`:none|minimal→thinking off;low→low;medium→**high**;
  high→high;xhigh|max→模板默认(max)。
- `GLM53_TF_EFFORT_FIELD=1`:认 OpenAI 顶层 `reasoning_effort`(prod.env 已开)。
- `GLM53_TF_DEFAULT_EFFORT=high`:请求没点名 effort 且 thinking 开 → 注入
  **high**(省掉模板默认 max 的重思考)。prod.env 另有 MAX_TOKENS=131072。

当前 ACTIVE 栈(miaai TF 0.5.0)实测(17*23 探针,temperature 0):
- 顶层 `reasoning_effort` **原生生效**,无需补丁:none→思考关(3 tok);
  low|minimal→low(11 tok);high→high(11 tok);max→max(44 tok);
  **medium|xhigh→max(44 tok,注意 medium 不降档)**。
- 无服务端默认档:未点名的请求吃模板默认 **max**(比 jayleaton 栈的 high 重)。
- TF 0.5.0 `serve --reasoning-effort {low,medium,xhigh}` 帮助文本注明只针对
  Qwen3.8 模板,GLM 未见生效路径;start.sh 未传该 flag。
- 两栈差异小结:未点名默认(max vs high)、medium(降 high vs 原样 max)、
  minimal(off vs low)、请求省略 max_tokens 时上限(引擎默认 4096 vs
  jayleaton 131072)。portal 透传不改写,客户端可用顶层字段逐请求控制。

### dsh 一等 GLM 配置(2026-10-02)

Mac ~/.local/dsh_home/settings.yaml 的 ds-haitian(provider)下新增模型条目
`GLM-5.3-Flash-EXL3`(litellm DB 里本就有同名别名,与 deepseek-0731 同一
deployment,无需改 portal):input [text,image],contextWindow 1000000,
maxTokens 131072。reasoningEfforts 全档位 wire 映射(off: none / minimal: low /
low: low / medium: high / high: high / xhigh: max / max: max),已按两个引擎
(jayleaton patch 0150 与 TF 0.5.0 原生)的行为对齐:
- off 必须**发 "none"** 不能留空——pi-ai 对 off 空值的语义是"不发字段",
  在 GLM 模板上等于模板默认 max 思考(旧 deepseek-0731 条目的 off: null 即此坑);
- medium 显式发 high,绕开 TF 0.5.0 原生 medium→max 不降档;
- xhigh 发 max,两栈行为一致。
验证:portal 公网门逐档 curl 过(default/none/low/high/max 行为同直连 8890);
64x64 红 PNG 走 image_url 回答 Red;agent-default-model 临时切到该条目跑
`dsh --profile headless` 一次成功(已恢复原默认 deepseek-0731/max)。
注:dsh 模态词表只有 text/image,无 video 档可配。settings 备份
settings.yaml.bak-20261002-glm-entry。

### video 输入经 dsh 调用(2026-10-02)

MiaAI 仓库(TF 0.5.0,patches 0053-glm-many-media)的 video wire 格式:用户消息
内容部件 `{"type":"video_url","video_url":{"url":"data:video/mp4;base64,..."}}`;
限 4 clips/请求、64MB each、96MB body、2fps≤128 帧/clip、16384 token/clip、
32768/请求。dsh(pi-ai)所有已装 release(0.1.2/0.1.3-alpha)模态词表仅
text/image,`video_url` 客户端侧无法发出(settings 里 input 声明 video 会被
schema 拒绝)——原生不可行。

可行路径:helper 脚本 `execution/glm53-eval/glm-video-ask.py`(Mac 本地,
读 workspace .env 端点),dsh 会话里让 agent 用 shell 工具调用:
`python3 .../glm-video-ask.py <clip...> "问题" [--effort high] [--show-thinking]`。
验证:video_url 部件直连 8890 与 portal 公网门(litellm 原样透传)都通;
8 秒红/蓝测试片前后半段识别正确。注意:≤2 秒的极短片段采样帧过少会看不全;
engine VISION_URLS 默认 0,只收 data URL 不收 https URL。

## 缓存"全未命中"调查与修复(2026-10-02)

**现象**:LLM-Portal(nasubuntu litellm→gb10:8890)24h 1,449 请求、读 token 1391 万,
缓存命中仅 166 tok,dsh agent 会话(36-52k token 输入,~30s/发)逐行"未命中"。

**排查链**(全部实测,非推断):
1. 引擎缓存机制正常:同前缀三连发 42k tok——冷 21s/cached 0,热 0.25s/cached 41984;
   thinking/multiturn/tools/多档 effort 受控变体(C1-C5)全部命中;/metrics 累计
   cached_tokens_total 6.67M/8.34M(**引擎侧命中率 ~80%**)。
2. dsh 请求前缀完全稳定:MITM 抓包(本地 8899 转发日志代理)证实相邻请求 tools
   逐字节同序、前 5 条消息逐字相同、纯追加——非前缀发散。
3. 原样重放抓包体直连引擎也命中(10112/10117),排除请求内容因素。
4. 落库差异定位:非流式行 portal_cached_tokens 正确(41984×3);流式行
   prompt_tokens=3754(litellm 自家分词器只数 messages 不含 tools,引擎真值 10117)、
   prompt_tokens_details=null。
5. litellm 容器内同版本 SDK+mock 双形态实验钉死根因:**usage 挂在 finish chunk 上
   (TensorFold http.py 的非标准形态)→ litellm 流式记账丢弃 usage 并重数;OpenAI
   标准 `choices:[]` 独立 usage chunk → litellm 完整保留(含 cached_tokens)**。
6. 历史数据核实:jayleaton 时代(10-01 白天数千行)流式同样全 0——非引擎更换引入
   的回归;8 天累计 591M cached 全部来自非流式基准流量。"之前看得到"即那些。

**修复**(引擎侧,litellm 零改动,任何版本通吃):
- gb10:~/project/glm53-miaai-tf/overlay/http.py(原 .orig 备份):流结束改为
  finish chunk(不带 usage)+ 独立 `choices:[]` usage chunk + [DONE];
- start.sh rank0 docker run 加 bind mount 覆盖容器内
  tensorfold/cuda/http.py(备份 start.sh.pre-stream-usage);
- 正本镜像 execution/llm-profiles/20261001-tf-miaai-recipe/overlay/
  (http.py / http.py.orig / start.sh.diff)。
- 重启验证:直连流式出标准 usage chunk;过 portal 流式两连发(fill 6.59s/cached 0 →
  hit 0.27s/cached 10112),DB 落库 prompt=10117/10123、portal_cached_tokens=0/10112 ✓。

**遗留**:
- 历史流式行的 0 命中不可回填(usage 当时就丢了);
- jayleaton profile(patch 0110)同样是 finish-chunk 形态,若切回该栈需同样处理;
- litellm 升级不解决本问题(非标准形态在哪个版本都不保证兼容),不动网关。

### 上游回馈(2026-10-02)

排查确认 finish-chunk usage 形态源自 TensorFold 核心("as the Mac server's" 注释,
MiaAI patch 0040 / jayleaton patch 0110 均继承),非配方补丁引入。检索上游 issue
(usage/stream/litellm/cached_tokens/include_usage/finish chunk 六组关键词)无同类
报告后,已开 issue:**ashhart/TensorFold#216**
(https://github.com/ashhart/TensorFold/issues/216)——含影响数字、litellm SDK 双形
态最小复现表、建议修复(choices:[] usage chunk,门控两种方案)。本地 overlay 补丁
即该 issue 的验证实现;维护者表态后再决定是否转 PR(及 MiaAI 仓 patch 0054)。

### 上游进展与 v1.4 预备(2026-10-03)

- **#216 已关闭修复**:TF 0.6.3 起 `stream_options.include_usage` 时 usage 走独立
  chunk(tfolkman PR #246,ashhart 致谢本 issue)。本地 overlay/0069 降级为"配方
  引擎仍 0.6.0"的过渡——配方跟进 0.6.3 后即可删除。
- **MiaAI 配方 v1.4 发布**:官方收编 0054(#11 关闭,维护者另加两改进+6 个 GPU
  测试),另有 0063 kept-cap 淘汰、0061/0062 平滑并发流式、0060 keep-thinking
  (行为变化,`TF_GLM_CLEAR_THINKING=1` 可回)等。已按"先备后切"(AGENTS.md
  policy 2026-10-03)全备:独立目录/tag/profile。台账行 `tf-miaai-v14-prepared`,
  就位细节见 `execution/llm-profiles/20261003-tf-miaai-v14/PROFILE.md`。
- **overlay→构建期补丁的原因**:v1.4 有 5 个补丁(0036/0037/0044/0050/0059)
  同改 `tensorfold/cuda/http.py`,运行时整文件挂载会静默回退它们;0069 基于
  v0.6.0+68 补丁基底重新生成 diff,已回验可应用。

### v1.4 顶班验证与 v1.5 切换(2026-10-03 晚)

按用户指令先切 v1.4,途中上游又发 v1.5(同日),评估后 v1.5 按 PARALLEL=8 采纳:

- **v1.4 全电池通过**(顶班 ~40min):缓存含 61k(B2 1.19s/cached 60,992)、
  特性四项全 PASS;平滑流式两项**优于宣传**(4 路并发 p50 11ms vs 宣传 40;
  25k fill 干扰 max 82ms vs 宣传 230/旧版 818)。A1/A3 的 cached=1984 为 0054
  admit 语义预期(异图 key 不同清理对方深部 kept),断言已修正。
- **v1.5 = v1.4 + 8 流**(0070 serial-stop 对 8 流无感):0090(原 0069 改号)
  基于 70 补丁基底重生成;PARALLEL=8 → MULTI_WINDOW=64/reserve 19.6 自动。
- **v1.5 实测**:缓存 6/6、61k 热身后 1.34s(与 v14 持平)、0090 replay
  cached=448/501、**8 并发聚合 440→611 tok/s(+39%,宣传 +27-32%)**,每流
  gap p50 15ms/max 22ms,8 路事件数一致无饥饿。
- 流程上首次完整走通"先备后切":v14 顶班 → v15 构建好后一键接管,全程 8890
  无空窗(v15 激活窗口即重启时长 ~6min)。
- 遗留跟踪:上游 #43/#44(0071,共享 system prompt 恢复挤掉写入方 kept,
  多 agent 直接相关,PR 未合并);配方跟进 TF 0.6.3+ 后删 0090(本地改号件)。

### "prepared" 勘误与权重切换成本(2026-10-03 晚)

为切专用 checkpoint(4bpw-TensorFold)排查"prepared 预构建"时确认:

- **引擎侧不存在 per-checkpoint 的 prepared/预构建产物。** TR3 快照带
  `materialization-receipt.json`(complete:true)——EXL3-MCG 量化表出厂即物化
  在 120 个分片内;新 4bpw checkpoint 虽无独立 receipt,miav15 镜像
  `tensorfold info` 直接读通(glm5_next/45 层/exl3 4-bit)。磁盘侧只有
  `~/.cache/tensorfold-glm53/<patch-hash>` 内核缓存(每镜像 128-142M)。
- 历史说法"prepared 77G / ~1h 重建"实指 **prepare.sh 的就绪态**(镜像+权重+
  worker 副本)在缺失时的重建 = 重新走下载+同步;与引擎无关。离线优先短路 +
  提前下载/fabric 同步后,该场景不再发生。
- **因此换权重的真实成本 = 一次重启窗口**(权重加载 ~285s 实测),前提三件:
  权重双机就位、内核缓存热(镜像 hash 未变)、`tensorfold info` 预验证。
  激活后先跑热身探针(fresh-boot autotune:61k 首跑 3.4s → 热身后 1.34s)
  再接 portal 流量;不同量化批次的权重重跑精度门禁。
- 台账 tf060 行已加勘误标记;AGENTS.md "Recipe Version Rollout" 增第 7 条
  (换权重同流程先行)。

### tf060 上 agent 流量"全未命中"第二阶段:请求重叠导致状态不落库(2026-10-02 晚)

> **⚠️ 本节结论已被当晚第三阶段证伪并取代**(见下):"重叠不落库"系实验设计伪象——
> E2/E4 探针 prompt 仅 42 token,低于引擎 64-token 缓存网格,cached=0 是必然;
> portal 侧时间线证明 bd16 miss 流量完全串行、无重叠。以下仅留作记录。

portal 修复后 dsh agent 流量在 dashboard 仍逐行"未命中"(MBA bd16 64-66k、
macmini e2bc 163-166k,GLM-5.3-Flash-EXL3 @ tf060)。复测结论:**门户记账忠实,
引擎侧真 0 命中,根因是重叠请求窗口内完成 prefill 的状态不被保留**。全部实测:

1. 计数器忠实:agent 66k 请求后引擎 `prompt_tokens_total` +66,399 而
   `tensorfold_health:cached_tokens_total` +0;同刻探针请求 +3008 立即入账。
2. 顺序场景一切正常:直连 3k 两连发第二发 cached=3008/0.45s;多轮追加形态命中;
   **60k 会话追加 cached=59,968**——大小、tools/多轮形态均排除。
3. 重叠实验(/tmp/probe_big_overlap.py,gb10 本地):长生成进行中发出的新请求,
   其 prefill 完成后 1 秒同 prompt 重发 cached=0(状态没落库);重叠窗口结束后
   旧状态恢复可命中(0.55s/cached=3008)→ 重叠不销毁旧状态,只是新状态不保留。
   级联:agent 请求永远处于重叠窗口(两台 Mac 并发 + agent-team 并行子代理 +
   163k 会话单发 2-3 分钟、间隔 ~48s)→ 会话状态从未落库 → 每发全 0。
4. 门户无责复核:过 litellm 两连发,usage `prompt_tokens_details.cached_tokens=3008`
   原样透传(tf060 overlay 在容器内确认挂载生效,marker "usage-only chunk" 存在)。
5. 延迟旁证澄清:引擎在 prefill 完成前先发 role chunk,portal "首字延迟 419ms"
   不代表命中;66k 冷 prefill ≈30s(60k 实测 34.8s)+ 解码与 59.9s 总时长自洽。

环境:`TF_GLM_MULTI_LONE=0`、`TF_GLM_MULTI_PREFILL=1`、`TF_GLM_PREFILL_OVERLAP=2`、
`TF_GLM_SHARED_PREFIX=1`、`CACHE_ENTRIES=32`、`CACHE_GIB=12.5`(池 2,582,528 tok,
容量充足,排除驱逐)。注意台账 2026-10-02 行:MULTI_LONE=1 时代交错会话 warm ≈0,
不能简单切回;疑似上游 TensorFold 重叠路径(chunked fill while decode)状态保留
缺陷,与 #216 相互独立。

**待办**:① 线上单会话静默两连发验证(cached 应 ≈ 会话长度);② 缓解=dsh
agent-team 限串行/错峰两台 Mac 重会话;③ 根治=立 A/B 行,以重叠探针为门禁试
`TF_GLM_MULTI_LONE=1`、`TF_GLM_MULTI_PREFILL=0`、`TF_GLM_PREFILL_OVERLAP` 档位,
结论喂 ashhart/TensorFold(可并 #216 追问)。

### 第三阶段:真根因 = 客户端 dsh 0.2.0-rc.1 每发请求的 prompt 头部不稳定(2026-10-02 晚,portal DB 定案)

> **⚠️ 本节结论已被第四阶段证伪**:用户在 MBA 用 dsh 0.2.0-rc.1 新开纯文本会话立即
> 恢复命中(13:48 两行 cached 1408/1728)——版本无关。版本聚合的"0% vs 97%"是
> 混杂变量:0.2.0-rc.1 的行恰好全部来自那个含图会话,OpenAI-JS 行全部来自纯文本
> 会话。以下留作记录。

方法:直接查 nasubuntu litellm postgres(`LiteLLM_SpendLogs`,含 startTime/endTime/
portal_cached_tokens/`request_tags` 内 User-Agent),对 bd16(MBA)按客户端版本聚合
48h 行为:

| 客户端(同一把 bd16 key、同机同引擎) | 行数 | prompt 累计 | cached 累计 | 命中率 |
|---|---|---|---|---|
| dsh **0.2.0-rc.1**(09-30 14:21 起) | 163(GLM+DS) | 5.70M | **64** | ≈0% |
| OpenAI/JS 6.26.0(同机其它路径) | 85 | 3.32M | 3.23M | **97.3%** |
| 无 UA 探测行(13:35 后) | 41 | 1.07M | 0.96M | 89.7% |

对照组:e2bc(macmini)= dsh **0.1.2-rc.1**,160k 会话命中 99.8%;hermes/探针全命中。

排除链(全部实测):
1. 引擎内容确定性键控:`user`/`metadata`/session 字段变化不影响命中(直连两连发
   cached=3008);tools 稳定可命中(3136);60k 追加命中 59,968;
2. 请求重叠无关:bd16 miss 流量在 portal DB 里完全串行(上一发结束 ~1.5s 后下一发
   才开始);
3. 大小/模型名/图视 token(img_tok 全空)/deployment 路由(model_id 相同)无关;
4. **miss 行引擎明确上报 cached_tokens: 0**(metadata.usage_object 非空),portal
   记账忠实;
5. 最小增量反例:旧会话第 2 发仅 +316 token、间隔 21s、引擎无其它流量,仍 0 ——
   只能解释为**渲染后的 prompt 头部(token 1 起)每发不同**,64-token 网格内即分叉。

dsh 0.2.0 npm 包结构(0.1.x 为 pi-coding-agent 单体,0.2.0 重构为 dsh-* monorepo):
新增 `dsh-time-context`(每请求注入时间快照 user 消息——但为**尾部追加**,非头部,
单独不足以致 0)、`dsh-persona`/`dsh-agent-instructions`/`dsh-mcp-client`(tools
动态枚举)等。头部易变内容的具体来源需客户端侧抓包比对相邻两发请求体前 N 字节
(system message + tools 序列化)确认。

**处置**:MBA 上 dsh 0.2.0-rc.1 → 回退 0.1.7-rc.2/0.1.2 复测(应立即恢复命中);
或向 deepseek-harness 报 bug。同机 OpenAI SDK 路径不受影响。第二阶段待办②③作废。

### 第四阶段(最终定案):含图请求被引擎整体排除在前缀缓存外——TensorFold 不写也不读(2026-10-02 晚)

**触发条件**:用户确认 miss 会话的唯一特殊性 = 对话里贴了一张截图;同机 dsh 0.2.0-rc.1
新开纯文本会话立即全命中(portal DB 13:48 两行 cached 1408/1728)。第三阶段的版本
结论系混杂变量(0.2.0 的行恰全来自含图会话),作废。

**引擎受控实验**(gb10 直连 8890,/tmp/probe_vision*.py,64×64 红 PNG data URL,
稳定 ~2k tok system 头 + ~2k filler):

| 实验 | 结果 |
|---|---|
| V1a/V1b 含图请求逐字节原样重发 | 两次均 cached=0,墙钟同冷(2.45s)——**客户端字节稳定性无关** |
| V2/V2b 含图轮次后追加文本轮,原样重发 | 均 cached=0 |
| V3 与含图请求同 system 头的纯文本首发 | cached=0——**含图请求连 system 块状态都没写** |
| V4 文本重发(前置 V3 已预热) | cached=3968 ✓ 文本路径健康 |
| V5 含图请求共享 V4 已预热的文本头 | cached=0——**含图请求也不读缓存** |
| V6 V5 之后文本再发 | cached=3968 ✓ 无污染 |

**结论**:TensorFold 0.6.0(MiaAI vision patch 0053 线)对含 image part 的请求
**完全旁路 shared-prefix 状态**:不写、不读。一个会话只要带一张图,每步 agent loop
全价重算整个历史(该会话 07:34-13:27 共 ~163 发、5.7M prompt token、累计命中 64;
66-80k/发 ≈ 30-60s 冷 prefill,即 dashboard"总延时都很长"的主因)。

**排除项**:非 vLLM(--mm-encoder-tp-mode 等参数不存在于本栈);非 litellm 重编码
(V1b 直连引擎原样重放仍 0);非 dsh 版本/客户端(纯文本即命中);引擎文本路径、
门户记账、tf060 usage-chunk 修复均正常。

**处置**:
- 使用侧(立即):重步进的长会话不贴图;图片看图任务单独开会话,结论以文本带回主会话。
- 上游:值得报 ashhart/TensorFold(独立新 issue,与 #216 无关):vision 请求被排除在
  shared-prefix retention 之外,哪怕前缀中文本头逐字相同;附 V1-V6 最小复现。
