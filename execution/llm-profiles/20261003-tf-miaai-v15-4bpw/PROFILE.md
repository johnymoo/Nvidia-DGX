# Profile: 20261003-tf-miaai-v15-4bpw(v1.5 配方 + 专用 4bpw-TensorFold 权重)

**状态:生产 ACTIVE(2026-10-03 深夜激活)。** v1.5 配方(1576746)不变,同镜像
`tensorfold-glm53:v0.6.0-miav15`(a1408dfa,71 patches 含本地 0090),**权重从
TR3-4bpw@024db9f7 切至专用 `GLM-5.3-Flash-EXL3-4bpw-TensorFold@078455ff`**
(~166GiB,83 分片,双机 CX7 就位)。PARALLEL=8。配方/镜像细节见
`../20261003-tf-miaai-v15/PROFILE.md`,此处只记本变体差异。

## 与 TR3 的切换要点

- **无预构建**:EXL3-MCG checkpoint 出厂即物化(TR3 带 `materialization-receipt.json`
  complete:true;本 checkpoint 无独立 receipt 但 miav15 `tensorfold info` 直接
  读通:glm5_next/45 层/exl3 4-bit)——切换成本 = 一次重启窗口(权重加载
  ~285s),内核缓存同镜像 hash 直用(2026-10-03 勘误,见 AGENTS.md 第 7 条)。
- **首启撞 RoCE 重启竞态一次**:第一次激活 rank 0 在首轮 all-gather 报
  "RDMA write to rank 0 failed: transport retry counter exceeded (vendor_err
  0x81, hca 1)"——旧容器 RDMA 资源刚拆除、链路未就绪(jayleaton 线 start.sh
  已加固的同类问题,MiaAI 配方 start.sh 无此守卫)。**20s 静默后重试一次即
  过**,两 rank 0 fatal/NCCL/OOM。后续:可给配方提 start 级 RoCE 重试补丁
  (候选 0091)。
- local.sh 仅改 MODEL_ID/MODEL_REVISION 两行;独立目录 `glm53-miaai-tf-v15-4bpw`,
  TR3 版 `20261003-tf-miaai-v15` 保留一键可回。互斥四方(v06/v14/v15/本)
  停止列表互相包含。

## 验证(2026-10-03 深夜,gb10 直连;与 TR3 数字逐项同级)

- 缓存电池 **6/6 PASS**:T2 3968/4020;V2 同图重发 4032(99.7%);61k 模式同;
  A1/A3 止于 system 块且红/蓝答案正确(新量化质量初判正常)。
- 0090 usage chunk:replay cached 448/501。
- **8 并发聚合 ~613 tok/s**(TR3:611),每流 76.7 tok/s、gap p50 15ms/max 20ms;
  4 流单流 ~110 tok/s。
- keep-thinking(+27 tokens)/thinking 别名/平滑流式(p50 11ms)全 PASS。
- **精度门禁已过(2026-10-03 深夜,`accuracy-compare/abl-switch/report-4bpw-vs-tr3.md`)**:
  GSM8K **79/80**(TR3 77)、CMMLU **69/80**(TR3 70)、开放题 GLM-5.3 盲评换序
  **8.50 vs 8.47,8 题全平**(16 次独立裁判)——与 TR3 质量同级,切换定稿。
  作答腿 portal key 为脱敏占位,改 8890 直连(同引擎同采样默认,报告已注明);
  客观题脚本判分同 10-01 口径,155/160 有效作答(5 题格式缺失按错计)。
