# jayleaton/glm53-tensorfold-spark 评估（2026-09-30）

克隆：`planning/01-raw/glm53-tensorfold-spark`（HEAD 5624dfc，2026-09-30 release）。
引擎：**TensorFold**（ashhart/TensorFold 0.3.4，MIT，pinned 子模块，非 vLLM）+ 71 个
构建期 patch（每个有 `GLM53_TF_*` 开关、默认关，`docs/PATCHES.md` 全记录含未采纳项）。
权重：**abliterated EXL3 4-bit**（neko-legends，gated）。双 Spark TP=2，CX7 RoCE。

## 与现网/mmastrac 三方对照（RigMark/单流口径）

| 口径 | 我们 B12X NVFP4（生产实测） | mmastrac TP=2 NVFP4（Phase 0 就绪） | TF EXL3（上游 receipt） |
|---|---|---|---|
| decode struct c1 | 59.0 | 89.5 | 88.8 |
| decode prose c1 | 34.3 | 36.4 | 43.0 |
| decode code c1 | 未测（口径） | 60.5 | 67.9 |
| C4 聚合 | 115-127（struct/portal 口径） | 130（code/RigMark） | 91.0（code/RigMark）；混合 70-80 |
| 冷 prefill 32k/64k | 1,421-1,818 | 2,929/2,864（全实验层） | 1,634/1,620 |
| 同 prompt 重放 TTFT | 4608 量子对齐（数秒级） | vLLM 前缀缓存（块粒度，~8-11k tok 重算） | **0.22-0.27s**（64-token 重放，257k tok/s） |
| 会话恢复 | 前缀缓存 | 无专门机制 | **NVMe tier 0.42s**（39k 会话，重启后仍可） |
| 重启到就绪 | ~2.5 min | ~3.5 min（快照） | **22-23 s**（prepared 权重） |
| 上下文 | 500k ×2 req | 160k 默认（500k 可覆盖未验） | 1M 池 4 req 共享（单 req 可到 1M） |
| 视觉 | ✓（6/6 历史） | 未测 | ✓（0500 patch，实测 0 错字） |
| 工具调用质量 | 稳定 | 贪心分歧 0/40 | harness 200/210，0 损坏 |
| 成熟度 | 生产 5 周 | 上游 README 表级 | WIP：一对机器 4 天（W1-W17），负结果全公开 |

**读法**：TF 的卖点不是纯吞吐——单流与 mmastrac 同档（+50% struct vs 我们）、
C4 反而低于我们现网口径，而是**agent 工效**：同 prompt 重放 0.2s、NVMe 会话秒恢复、
22s 重启、共享系统提示词（4 子代理突发 72s→28s）。prefill（1.6k）低于我们现网
（1.7-1.8k）和 mmastrac（2.9k）。

> **2026-09-30 实测修订（切盘后，portal 同口径套件，详见 03-core cutover 文档表）**：
> 上表 TF 列的上游 receipt 口径低估了它在我们栈上的表现——实测 decode struct c1
> **101.7**（我们 59.0 的 +72%）、prose **52.7**（+54%）、cc4 struct **177-234**
> （我们 115-127 的 ~1.8×）、cc4 think **222-224**（+78%）；prefill 16k/32k 持平、
> 128k −25%。"C4 低于我们现网"的判断**作废**（那是 RigMark code 口径；
> 我们 struct 口径下 TF ~2×）。TTFT 全面减半以上。

## 可行性：高（base 权重零下载）

**关键发现（2026-09-30 实查）**：
1. **base TR3-4bpw EXL3 权重 164G 两台都在**（`~/.cache/huggingface/hub/models--Mia-AiLab--GLM-5.3-Flash-EXL3-TR3-4bpw`，
   9 月 GLM EXL3 评测遗留；README 证实 Mia-AiLab 镜像 = brandonmusic 逐字节相同）。
   → base 路线**零下载**即可试。上游所有数字在 abliterated 权重上测的，base 为
   未测路径（作者自己在 DRAFTER-SEARCH 里列了该权重，预期 draft 接受率更高：
   drafter 是对 base 训的），质量需我们自己的门禁确认。
2. abliterated 路线：gated 仓库需 HF 账号申请 + ~160G 下载（约 1 天）+ 内容政策
   变化（去审查模型上业务 portal）——**不推荐**，除非用户明确要。
3. DFlash2：两台都有 rev **dc77ff1c**；TF 生产 pin 是 **7d74cdd**（上游证据：同仓
   库三个 revision，两个较新的一无所获、一个 prose −6%）。2.2G，需补拉。
4. `sudo -n`：仅内存门禁用（drop_caches），脚本优雅降级（"refused" 只打日志），
   gb10-2 无免密 sudo 不阻塞。
5. 网络：CX7 口 enp1s0f0np0（192.168.192.x）✓；config 里预设的 f1 名需改 f0；
   端口 8000 空闲；head→worker 免密 ssh ✓（Phase 0 实证）。
6. 构建：`nvcr.io/nvidia/pytorch:26.07-py3` 拉取 + nvcc 编译——**昨日 OOM 教训：
   此类重主机操作必须错峰，构建放窗口内（生产已停）做**。
7. 磁盘：prepared 权重 +83G/节点 + NVMe session tier ≤64G（可调小）；gb10-2 余
   434G，够但建议 tier 配 16G。

**上游自曝的负面（窗口门禁要覆盖）**：
- W17 内存门禁全线未达标：4×250k 压力后 MemAvailable 最低 6.0-7.5 GiB（无 OOM
  但余量薄；单 req >314k 会让 allocator 长到 ~16G bound，0550 修复项未采纳）。
- FP8 latent KV 与 bf16 贪心输出在前 0-78 token 内分歧（15/20 prompts）——质量
  门禁照跑，但"bit 一致"预期要放下。
- RoCE all-gather 限 256KiB，出过错一次（2MiB mismatch），失败自动落 NCCL。
- Abliterated MMLU-200 88.0%（q4mse 重量化 13/200 答案改变）；我们 base 权重
  需重测该口径。
- API 无 logprobs、n>1 拒绝——portal 若有依赖需查。

## 建议：单窗口双候选（一次停机测两家）

Phase 0（mmastrac）已全就绪；TF 准备仅需：clone+config（现在可做，轻量）、
DFlash2 7d74cdd 补拉（2.2G，现在可做）、镜像构建（**放窗口内**）。窗口流程：

    停 B12X → [mmastrac] boot+gate 套件（~1h）→ down →
    [TF] build+boot+gate 套件（~1.5h）→ 择优保留 or 全回退

保留判据沿用 phase0-prep 文档 + TF 侧加：内存压力线（MemAvailable ≥6G）、
exact 10/10、重放/会话恢复实测、MMLU-200 ≥86（base 权重预期 ≥88）。
若两家都不达标 → `start-nvfp4.sh` 2.5min 回生产。
