# GLM EXL3 sibling 悬崖：上游修复状态核查（2026-09-25）

Status: desk 核查（本地克隆已 fetch 至 origin/main = PR #263, 2026-09-24）。
前置：用户确认 DFlash2 非商业许可对自用不构成约束；BIOS +1.9 GiB 后 EXL3 KV 池
重估算见会话记录（450k 约 2.0–2.2×、500k 约 1.8–2.0×，待 boot 实测）。

## 结论

**机制层面已解决，且根因与我们的悬崖完全同源；但修复是 opt-in（默认关），
且只在"多条长历史 + 间歇回访"型负载上被上游资格测试背书——恰好是我们
agent/sibling 场景的形状。** 需要一次验证窗口用我们自己的 agent 阶梯确认。

## 根因（上游 DESIGN-apc-per-group-retention.md，Rev 2 2026-08-31）

- GLM-5.3-Flash 混合 KV 有 7 个 group、单一 BlockPool、全局唯一 block id。
- DFlash2 drafter 的 SWA 组（gid 6）走 padded slot-share：块 64 token、**零字节**
  但每个 block id 按整 MLA 页（2351104 B）计价——即每 64 个 draft token 吃掉
  一个"满价"id，一个 28,672-token 前缀仅 drafter 就占 448 个满价 id。
- 后果：**block-id 空间被 drafter 洪水灌满，MLA 主前缀缓存块被 LRU 挤出局**——
  这就是 09-21 A/B 里 EXL3"cached=0、每步 155–160 s"悬崖的机制。是 id 空间
  耗尽，不是 KV 字节不够（这解释了为何当时池 1.51× 仍然悬崖）。

## 修复状态

- PR #83（nood-co1/Blockbrain）per-group retention + 我方（上游）扩展资格测试，
  **2026-09-10 接入主线 launcher**（b1c5f8e/3296d67，"pre-stop artifact gate"）。
  我们的克隆 #219（09-19）就已包含，但**默认 unset = dense（坏的旧策略）**——
  09-21 悬崖测试跑的正是 dense。
- 开关：`GLM53_APC_RETENTION_INTERVAL`（全局，0 = 稀疏/边界保留）+
  `GLM53_APC_RETENTION_INTERVAL_SWA=0`（drafter 边界保留 + draft 块降驱逐优先级、
  先于 target 释放）。Mamba 稀疏保留重放检查点；DFlash 窗口仅在 EAGLE 验证成功
  后复用，失败则回退重建（上游 L5a 门禁盯接受率不回退）。
- 互补项：#238 compact DFlash2 共享 KV 页（`GLM53_DRAFT_KV_COMPACT=1`）把
  每 请求 drafter id 占用从 65 降到 6。
- 上游资格数据（262k/MNBT 2048/util 0.82，两节点 CX7 同拓扑）：0/0 下
  28,672-token 前缀在 tail 64–2048 全保留、repeat TTFT 2.623→0.302 s（−90%）、
  **零抢占**；四条独立 210K 历史并存、~2.5 s 回访。
- 上游同样诚实的边界：**"sparse retention 不是普适性能升级"**——128K 匹配对比中
  90% 深度编辑场景反而更差；README 明言默认保持 unset，除非负载形状吻合。
  另注：SWA-only 稀疏 + dense target 是未资格化的独立配置，不适用 0/0 结论。

## 映射到我们的负载

dsh/agent 型负载 = 主 agent 长历史 + sibling 大请求挤占 + 间歇回访——正是
0/0 被背书的场景形状；菜单/短 prompt 场景不受悬崖影响，无需 retention。

## 建议验证窗口（✅ 已执行，2026-09-25 17:15–20:15）

**结果：悬崖机制确认被 retention 消除（ladder p50 6.83s vs dense 155–160s，22×），
drafter 接受率无损（accept/step 7.0）；但未过 ≤3s 门禁（B12X 参照 1.84s）——
不升级为 agent 路由，保留为可切换的结构化生态位 profile。**

实测（500k ctx / util 0.885 / retention 0/0 / GHCR v1.6-era 镜像，无 MOE_FAST）：
KV 池 631,278 tok（1.26×@500k，低于桌面估算 ~1.0M——500k 单请求工作区吃掉
预期外内存，ctx 依赖项坐实）；count-200 73.9 tok/s、prose 31.3、cc2 结构化
~106、cc4 结构化 ~165（此腿仍胜 NVFP4 的 133）、cc4 think-on 61.9（NVFP4 B3
66.7 反超）、阶梯 2×200k p50 6.83s。与 NVFP4 的剩余差距 = prefill −40% + 池
1.26× vs 2.08×，换 #219+ 镜像（恢复 MOE_FAST，约 +7–9% decode）不可闭合。

执行中的坑（复用必读）：新 kit 必填 HEAD_IP/WORKER_IP/PORT=18888/
NCCL_IB_GID_INDEX=3 + HEAD_CX7_IB/WORKER_CX7_IB=rocep1s0f0 + HEAD_CX7_IF/
WORKER_CX7_IF=enp1s0f0np0（本板 netdev 与 RDMA 后缀不对应，默认推导 enp1s0f1np1
不存在）；SKIP_BUILD=1 跳过 stamp 重建（基础镜像 digest 拉取在 head 上报
containerd commit-digest 错，未解决）；**互斥停止的教训：EXL3 worker 容器在
worker 节点上，llm_stop_all 只停 head 侧会残留并饿死 NVFP4 NCCL 初始化
（已修：llm-common.sh 现 ssh 到 worker 停 glm53-exl3-worker）**。

完整门禁输出与 profile：`~/project/LLM/profiles/20260925T1715-exl3-450k-retention/`；
台账 EXL3 行见 `11-gb10-config-ab-ledger.md`。回滚/切换照常走 active-profile.sh。

## 结论
