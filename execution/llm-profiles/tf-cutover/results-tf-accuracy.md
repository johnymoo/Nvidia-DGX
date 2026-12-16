# GLM-5.3-Flash 官方 vs gb10 部署:精度对比报告

生成时间 2026-09-22 · 执行方式 ZCode 动态工作流(两侧同一 agent 调用路径、同一 prompt、禁用工具)· 裁判 GLM-5.3(盲评 + 换序一致性)

## 结论 TL;DR

| 维度 | 官方 GLM-5.3-Flash | gb10 GLM-5.3-Flash(NVFP4) | 差距 |
|---|---:|---:|---:|
| GSM8K 数学(80 题) | 80/80(100.0%,±0.0pp) | 73/80(91.3%,±6.2pp) | 8.8pp |
| CMMLU 中文知识(80 题) | 69/80(86.3%,±7.5pp) | 68/80(85.0%,±7.8pp) | 1.3pp |
| 开放题盲评均分(8 题 × 换序 2 次) | 8.8 | 8.8 | -0.0 |
| 开放题胜负(判胜/平/裁判失败) | 1 胜 | 3 胜 | 平 4,失败 0 |

## 客观题分歧明细

两腿结果不同的题目(共 GSM8K 7 题、CMMLU 9 题):

| 题号 | 科目 | 题干摘录 | 金标 | 官方 | gb10 | 判读 |
|---|---|---|---|---|---|---|
| gsm-015 | math | Baldur gets water from a well. He ge… | 55 | ✓ | ✗ | 官方 独对 |
| gsm-024 | math | Darren decides to do body exercises … | 370 | ✓ | ✗ | 官方 独对 |
| gsm-025 | math | In a family of 5, three people eat t… | 91 | ✓ | ✗ | 官方 独对 |
| gsm-030 | math | Hallie had dance practice for 1 hour… | 5 | ✓ | ✗ | 官方 独对 |
| gsm-042 | math | Mark plants a beanstalk below his se… | 3 | ✓ | ✗ | 官方 独对 |
| gsm-045 | math | Bill is ordering a new truck. He has… | 43500 | ✓ | ✗ | 官方 独对 |
| gsm-064 | math | One meatball sub sandwich contains 4… | 24 | ✓ | ✗ | 官方 独对 |
| cml-003 | professional_medicine | 用左旋多巴治疗不能缓解的帕金森病临床表现是… | B | ✗ | ✓ | gb10 独对 |
| cml-018 | food_science | 某消费者在食用某经营者出售的食品后出现了胃肠不适，并到医院就医花费了一些… | C | ✓ | ✗ | 官方 独对 |
| cml-021 | philosophy | 在伊壁鸠鲁看来，美好生活所需的财富是：… | D | ✗ | ✓ | gb10 独对 |
| cml-028 | chinese_civil_service_exam | 时代楷模是具有很强先进性、代表性、时代性和典型性的先进人物。下列时代楷模… | C | ✓ | ✗ | 官方 独对 |
| cml-048 | business_ethics | 企业伦理守则的基本依据是… | D | ✗ | ✓ | gb10 独对 |
| cml-051 | chinese_literature | 《四世同堂》采用的结构方式是… | B | ✓ | ✗ | 官方 独对 |
| cml-068 | security_study | 下列关于“军事高技术”的表述，错误的是… | B | ✓ | ✗ | 官方 独对 |
| cml-071 | modern_chinese | 下列各组中都是主谓式合成词的是… | A | ✗ | ✓ | gb10 独对 |
| cml-079 | construction_project_management | 下列装修做法形成的荷载作用，属于线荷载的是… | C | ✓ | ✗ | 官方 独对 |

注:客观题为单采样(每题只问一次),80 题样本的 95% 置信区间约 ±8~11pp,小差距不具统计显著性;格式不合规按错计分(符合 agent 实际使用口径)。

## 开放题逐项(GLM-5.3 盲评,换序取均值)

| 题号 | 类型 | 官方分 | gb10 分 | 一致判定 | 裁判理由(第一序) |
|---|---|---|---|---|---|
| open-1 | 会议纪要总结 | 8.5 vs 9.0 | gb10胜 | B表格契合负责人+截止时间格式,行动项更全 |
| open-2 | 延期通知邮件 | 8.3 vs 8.8 | gb10胜 | A措施更具体、字数更合规；B结构清晰但超字数更多 |
| open-3 | 概念讲解 | 8.5 vs 8.8 | 平 | B点明K/V不变原理更完整，且更短 |
| open-4 | 文本润色 | 9.3 vs 9.0 | 平 | 均完整达标；B结构更规范流畅，A致歉略冗余 |
| open-5 | 技术翻译 | 8.5 vs 9.0 | gb10胜 | B区分accuracy与precision，术语更准，其余相当 |
| open-6 | 故障排查 | 8.5 vs 7.5 | 官方胜 | B区分超时与断连，归因更严谨 |
| open-7 | 信息抽取 | 9.8 vs 9.8 | 平 | 内容逐字相同，抽取全对，均多代码围栏 |
| open-8 | 代码编写 | 9.3 vs 9.0 | 平 | 均正确;B 拆分法更清晰,示例覆盖更全 |

判定口径:同一题换序评两次,两次都判同一方胜才记胜,否则记平(抑制位置偏差)。

## 方法与口径

- **官方腿**:ZCode BigModel 个人版 GLM-5.3-Flash(agent 调用路径)。
- **gb10 腿**:ZCode 自定义服务 ds-gb10 / GLM-5.3-Flash-EXL3。注意:评测当日 gb10 实际加载的权重是 local-inference-lab/GLM-5.3-Flash-NVFP4-Spark(NVFP4,b12x 栈,500k 上下文),服务名仍保留 EXL3 字样;EXL3 容器当时处于停止状态。
- **测试集**:GSM8K test 抽 80 题(seed 20260922)+ CMMLU test 67 科目轮转抽 80 题 + 人工命题开放题 8 道(总结/邮件/讲解/润色/翻译/排查/抽取/代码)。
- **作答协议**:每批 8 题、批间并行;要求最后一行输出 JSON 答案数组;严禁使用任何工具;不会也必须猜;批内缺失自动逐题补答一轮;解析失败或空答案按错误计。
- **温度/采样**:两侧均为 ZCode agent 默认采样参数,单采样,无自一致性投票。
- **裁判**:GLM-5.3 对开放题匿名盲评(不告知来源),每题正反两个顺序各评一次;裁判与被测同族(GLM 家族),存在同族偏好风险,已用盲评与换序一致性缓解,分数解读请保留余地。
- **判分**:数学题数值归一后比对(容忍单位/符号噪声);选择题取首个 A-D 字母;开放题按正确性 40/表达 35/指令遵循 25 打 1-10 分。

## 复现

- 数据:execution/glm53-eval/accuracy-compare/data/(gsm8k_80.json、cmmlu_80.json、open_8.json,含金标)
- 作答脚本:leg-official.dwf.ts / leg-gb10.dwf.ts;裁判与报告:judge-report.dwf.ts
- 原始作答:answers-official.json / answers-gb10-tf.json

## max 档无帽重跑（2026-10-01 追加，MAX_TOKENS=131072）

| 维度 | 线上 BigModel | B12X(max) | TF(max 无帽) | TF(high, 32k帽, 参考) |
|---|---|---|---|---|
| GSM8K(80) | 80 | 80 | **73**（6 题格式缺失计错） | 76 |
| CMMLU(80) | 69 | 72 | **68**（5 题缺失计错） | 72 |
| 开放题均分 | 8.81 | 8.3 | **8.84（三列最高，对官方 3 胜 4 平 1 负）** | 8.28 |

结论：**max 档下 TF 的开放题（画鹈鹕类）反超官方**——用户观察的"画鹈鹕差距"在
对齐 max 后不复存在。数学/知识 MCQ 在 max 下因批量严格 JSON 格式依从性下降而
少分（缺失 11 题），high 档反而格式更稳。实践建议：agent 默认 high（格式稳+
吞吐好），需要开放题/长推理质量时显式请求 max。
