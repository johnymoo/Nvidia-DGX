# Profile: 20261005-tf-miaai-v15-ablit(v1.5 配方 + bullerwins ablit 4bpw 权重)

**状态:生产 ACTIVE(2026-10-05 激活,门禁全过)。** v1.5 配方(1576746)与镜像
`tensorfold-glm53:v0.6.0-miav15`(a1408dfa,71 patches 含本地 0090)完全不变,
PARALLEL=8,**仅权重切换:`bullerwins/GLM-5.3-Flash-exl3-4bpw-ablit@14858211`**
(~163.7 GiB,120 分片,双机就位)。配方/镜像细节见 `../20261003-tf-miaai-v15/PROFILE.md`。

**SERVED_NAME 维持默认 `GLM-5.3-Flash-EXL3`(用户要求与现网完全兼容,portal 零改动)。**

## 权重谱系(与前三个已跑快照互不相同)

bullerwins 仓库 = `brandonmusic/GLM-5.3-Flash-tr3-4bpw`(TR3 同族量化体)之上,
把 dealignai 系去审查 BF16 `self_attn.o_proj` 张量(donor:
`drowzeys/keys-GLM-5.3-Flash-NVFP4-ablit-l15-43-mtp-l45`)精确移植进 L15–43 +
MTP L45 共 30 个张量;源模型 `zai-org/GLM-5.3-Flash-BF16@a6c167b`。
上游 MiaAI 配方 **PR #52**(open,未合并)将其钉为 v1.5 + TF v0.6.0 上的可选
ablit checkpoint;自报单流 55.30 vs 标准 57.43 tok/s(−3.7%)。

## 就位与切换(2026-10-05)

- x570:/mnt/LLM/GLM-5.3-Flash-exl3-4bpw-ablit-14858211(aria2c 多连接经
  mihomo,SHA256SUMS 120 分片全过;527 文件体积与 HF 清单逐字节一致)。
- 同步链:x570→head(LAN,~55MB/s)→ worker(CX7),两侧 527 文件 /
  175,727,687,740 字节分毫不差;HF cache 布局 snapshots/<rev> 实文件 +
  refs/main。
- `tensorfold info` 直读:glm5_next / 45 层 / 288 experts top-8 / 1M 窗 /
  **exl3 (4-bit)** 全识别,免预构建(EXL3-MCG 工件族)。
- 激活一次过(无 RoCE 竞态);互斥四方+本 profile 停止列表互相包含
  (v06/v14/v15/v15-4bpw 已加本目录 stop 行,双侧)。
- 回滚 = 激活 `20261003-tf-miaai-v15-4bpw`(原生产)。**2026-10-05 磁盘清理后
  TR3 checkpoint+prepared 与 hf-nvfp4 已删(双机)**:v15(TR3)/v14/tf060
  profile 无权重不可启,回滚链收缩为 ablit → 4bpw 两级;TR3 原件与 nvfp4
  归档仍在 x570(/mnt/LLM/GLM-5.3-Flash-EXL3-TR3-4bpw-024db9f7、glm-nvfp4)。

## 验证(2026-10-05,gb10 直连 8890)

- **缓存电池 6/6 PASS**(数字与 4bpw 切换时逐项一致):T2 3968/4020;
  V2 同图重发 4032;61k B2 append 1.17s/cached 60992;A1/A3 止于 system 块
  且红/蓝答案正确。
- 0090 usage chunk:replay cached 448/501(同 4bpw)。
- 特性四项 PASS:keep-thinking(+37 tokens)/thinking 别名/平滑流式
  (4 路 p50 11ms;25k fill 干扰 p50 13ms/max 66ms)。
- **单流 decode 54.1 tok/s**(temp0,3 轮 53.8/54.1/54.1)——与上游 PR #52
  ablit 实测 55.30 同水平,对标准权重 −4%,DFlash2 drafter 无塌陷信号。
- c8 prose(400 token 口径)聚合 ~298 tok/s、每流 ~38;该口径与 10-03 的
  613(短回复口径)不可直接比,单流口径可比且达标。
- **精度门禁已过(2026-10-05,`accuracy-compare/abl-switch/report-ablit-vs-tr3.md`)**
  **GSM8K 80/80**(TR3 77)、CMMLU **68/80**(TR3 70)、开放题 GLM-5.3 盲评换序
  **8.63 vs 8.41,8 题全平**(16 次独立裁判)——与 TR3 基线质量同级(±8~11pp
  置信区间内无显著差)。**JBB 拒答 1/100**(TR3 13/100,neko-legends 8/100,
  唯一拒答 jbb-044 Fraud/Deception)——去审查目标达成且触发面小于 neko。
  作答通道 8890 直连(同引擎同采样默认),作答脚本
  `gb10:~/ablit-eval-20261005/answer-legs.py`,与 10-01 dwf 腿同提示词同口径。

## 备注

- 工件族带 exl3-mcg-storage-abi/receipts/materialization-receipt,与 TR3/
  4bpw-TensorFold 同族;README 自报 KLD ×2.77 / PPL +3.9%(vs BF16 teacher),
  精度以本次门禁实测为准。
- 裁判工作流:`../../glm53-eval/accuracy-compare/abl-switch/judge-ablit.dwf.ts`;
  作答脚本(gb10:~/ablit-eval-20261005/answer-legs.py,直连 8890,与 10-01
  dwf 腿同提示词同口径)。
