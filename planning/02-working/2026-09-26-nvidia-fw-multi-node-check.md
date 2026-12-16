# NVIDIA 侧固件更新排查（2026-09-26，只读检查）

问题：NVIDIA 那边固件升级有没有更新？之前的版本不建议多机更新。

## 结论（TL;DR)

1. **我们两台当前无可更新项**：gb10 上 `fwupdmgr get-updates` 显示 EC、UEFI Device
   Firmware 均为最新（"No updates available"）。现装 xFusion BIOS 01.53.05.01 /
   SoC 0x05000003（2026-08-31 capsule）/ EC 3.5.11 / USB PD 5.22，即 2026-09-21 维护
   窗口装的那批（存档 `~/fw-xfusion-20260921/`），就是 xFusion 线当前最新。
2. **"多机不建议更新"指的 FE 线旧回归，已修**：2026-01 的 DGX OS 更新引入 ConnectX-7
   hot-plug 省电（闲置 ~19W→1W），社区报告双机 NCCL all_gather 性能减半；
   **2026-02 版本已修复**（release notes 原文："Addressed performance regression noted
   by some users with multiple connected DGX Spark systems after updating to DGX OS 7.4.0"）。
   当前 release notes 无任何"多机勿更"告示。
3. **FE 版本号对我们不直接适用**：NVIDIA 明示版本仅适用 Founders Edition；我们是
   xFusion partner 机，走 xFusion capsule + LVFS 通道。FE 参考线（DGX OS 7.5.0，
   2026-07）：UEFI 1.110.13、EC 3.5.8、USB PD 0.5.22、SoC fw 2.155.11、driver
   580.159.03、CUDA 13.0.2。我们的 EC 3.5.11 / PD 5.22 编号上不落后（各家编号不同
   不可直接比大小，仅作存在性参照）。
4. FE 线 2026-06 还加了多机向能力（NVIDIA Sync Cluster Assistant 最多 4 台、NCCL
   2.30u1 三机环），说明多机已是上游支持路径，不是被放弃的配置。

## 对我们的操作建议

- 现在：不动。无新 capsule。
- 之后任何触及 **SoC/BIOS 或 CX7 行为**的 xFusion capsule 出现时：仍按
  `~/fw-xfusion-20260921/MANIFEST.md` 流程（维护窗口、SoC 先行、一次一 capsule 一重启），
  **升级后必须做 NCCL/RoCE 健康核对**再回生产：boot 行 RoCEnante live + cc2/cc3 bench
  与基线对比 + `/sys/class/infiniband/*/counters` 无异常重传。CX7 省电态正是当初
  all_gather 减半的机制，我们的负载全是 RoCE 集合通信，属最高敏感面。
- 检查命令（只读）：`fwupdmgr get-updates`（两台）；`cat /sys/class/dmi/id/bios_version`。

## 内核线（uname -r 视角，2026-09-26 补查）

用户澄清问的是内核：两台现跑 `6.17.0-1014-nvidia`（driver 580.142），是 2026-08-10
host-alignment 维护窗口**有意对齐**的版本（head 1008→1014 走 Spark OTA，见
`2026-08-10-host-alignment-plan.md`），不是随手遗留。apt 里 kernel meta
（`linux-nvidia*`）均未安装 → **内核不会被 apt upgrade 自动升级**，只有显式安装才会动。

当前可选：
- `linux-nvidia-7.0` candidate **7.0.0-1019.19~24.04.2**（noble-updates，tuna 镜像）——
  **有已确认多机回归**：NVIDIA 论坛（2026-09-11/14）"DGX Spark regression: kernel
  7.0.0-1019-nvidia causes NCCL/RoCE `ibv_reg_mr_iova2` ENOMEM；6.17.0-1032 works"。
  帖内提到 cma 内核参数可缓解；社区建议避开 driver 610.43.02 + kernel 7.0 组合
  （DGX OS 7.5.0 FE OTA 即捆绑此组合）。
- `linux-nvidia-6.17` candidate **6.17.0-1032.32**——该论坛帖实证 1032 多机正常，
  是目前"最新且确认可用"的 6.17 tip。中间版本 6.17.0-1021 曾有 nvidia-peermem
  vermagic 不匹配的报告（2026-07，路由 RDMA 场景）。
- 另注意 DGX OS 7.5.0 FE OTA 线（UEFI 5.36_0ACUM027）有用户报告**可见显存少 ~7.2GiB**
  ——对我们这种逐 GiB 抠显存的部署，FE OTA 线整体应回避。

**结论：留在 6.17.0-1014**。当前无任何功能需求迫使升内核；若将来必须升（安全补丁等），
目标选 **6.17.0-1032**（跳过 7.0 直到上游修 ENOMEM 回归），维护窗口内两台同升同验：
boot 行 RoCEnante live + cc2/cc3 bench 对基线 + `/sys/class/infiniband/*/counters`
无异常。升级命令与回滚（GRUB 旧内核条目仍在：1008/1014/1015/1016 均留着）按
host-alignment-plan 模式执行。

来源：
- [DGX Spark regression: kernel 7.0.0-1019 causes NCCL/RoCE ENOMEM（NVIDIA 论坛）](https://forums.developer.nvidia.com)
- [DGX OS 7.5.0 OTA ~7.2GiB less（NVIDIA 论坛）](https://forums.developer.nvidia.com)
- [NCCL Fails on Non-Adjacent Node Pairs / peermem vermagic（NVIDIA 论坛）](https://forums.developer.nvidia.com)
- [linux-nvidia-7.0 上架公告（Ubuntu 邮件列表）](https://lists.ubuntu.com)

## 来源（固件部分）
- [DGX Spark Release Notes](https://docs.nvidia.com/dgx/dgx-spark/release-notes.html)
- [DGX Spark OS and Component Update Guide](https://docs.nvidia.com/dgx/dgx-spark/os-and-component-update.html)
- [NVIDIA 论坛：NCCL all_gather Performance Halved on Dual Spark](https://forums.developer.nvidia.com)
- [Tom's Hardware: DGX Spark update cuts idle power (CX7 hot-plug)](https://www.tomshardware.com/tech-industry/artificial-intelligence/nvidia-dgx-spark-update-cuts-idle-power-by-32-percent-or-more-hot-plug-detection-on-connectx-nic-makes-for-a-more-efficient-ai-workstation)
