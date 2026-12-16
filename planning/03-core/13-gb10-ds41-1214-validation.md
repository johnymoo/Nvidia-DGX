# gb10 DeepSeek-V4.1-Flash-1214 切换与验证记录（2026-12-15 ~ 12-16）

集群：gb10（head 192.168.88.181）+ gb10-2（worker 192.168.88.198，CX7 192.168.192.198），TP=2。
Profile 正本：`execution/llm-profiles/20261215-tf-ds41-1214/`。fulander 集群另见 `12-fulander-gb10-runbook.md` 与
`execution/llm-profiles/20261216-fulander-ds41-1214/PROFILE.md`。

## 1. 切换历程

| 时间 | 变更 | 结果 |
|---|---|---|
| 12-15 | 1017（ablit）→ 1214 stock，配方 `f740dc9`，补丁 0001–0074 | 上线；冷 prefill 约 2.7K tok/s（1017 约 1.7K） |
| 12-15 | 切 derisked 变体（`74ebd4e1`） | 上线；fulander 同变体 |
| 12-16 | 试 A1：`KV_SPLIT=1` | **回滚**：触发上游 #173（BOS 标记洪泛），一条请求失控 33 分钟；`KV_SPLIT=0` 定为强制 |
| 12-16 | 临时 PARALLEL=3 | 观察用；随后测出 P4 总吞吐更高，恢复 P4 |
| 12-16 | 配方升级到上游最新 `67f7fe4`（补丁至 0076） | 两个集群同版本 |
| 12-16 18:37 | 4×479K 压测中 worker 被 memguard 杀（停服 21 分钟） | rank 1 预测最坏点 2.89 GiB，软线 2.5；见 §4 |
| 12-16 19:31 | vision 移到 head、memguard 2.0、关闭 fwupd 等服务后重启 | 预测最坏点 head 3.02 / worker 4.48 GiB |
| 12-16 19:36 | vision 加 glibc 调优（上游 PR #201）与 256 MiB LRU 缓存（PR #206），只重建 vision 容器 | 同图第二次 701 ms → 1 ms；fulander 同步 |
| 12-16 20:37–22:35 | 加上游 PR #189（0081，含图前缀缓存），重建镜像 `132e8c093f4e` | 含图对话追加轮首字 21.2 s → 0.4 s；停服约 2 小时，见 §8 |

## 2. 性能（同口径 bench.py，冷 prefill 用新 salt 避免 NVMe 会话缓存命中）

| 配置 | 冷 prefill | ×4 聚合 decode | 备注 |
|---|---|---|---|
| gb10 1017 | ~1.7K tok/s | 113 tok/s | 旧基线 |
| 1214 P4 KV_SPLIT=0（现行） | ~2.7K tok/s | 118 tok/s | |
| 1214 P3 | — | 103 tok/s | P4 比 P3 高约 15%，所以保持 4 路 |
| A1 `KV_SPLIT=1` | — | −3% | 且有 #173，否决 |
| A2 `PREFILL_PIECES` | 冷 prefill −10% | — | 否决 |

注意：第一次测 prefill 用了固定 salt，命中 NVMe 会话缓存导致数字虚高，已作废重测。

## 3. "4 路 × 512K" 的含义

1017 时代的池也是约 1.58M token。所谓 4 路 × 512K 指 4 个槽位每路**最多** 512K 上下文，而不是 4 路同时常驻 512K；
1214 的 `POOL_TOKENS=1572864` + `PARALLEL=4` 是同一个包络。超过池容量时由会话机制把冷对话卸到 NVMe（`SESSION_SLOTS=1`，
`SESSION_DISK_GIB=64`），重启后在 KV 格式不变的前提下保留，避免反复冷 prefill。

## 4. 内存事故与修复（12-16 18:37）

- 现象：4×479K 压测期间 worker rank 1 MemAvailable 跌破 memguard 软线 2.5 GiB，容器被杀，停服 21 分钟。
- 原因：vision sidecar 当时在 worker（`VISION_ON_WORKER=1`，仿 fulander），引擎日志预测 rank 1 最坏点只有 2.89 GiB。
- 修复：vision 移回 head（head 余量更大）；memguard 软线 2.0（引擎自身 FLOOR_HARD 2.0 / SERVE_DIP 2.0 仍在）；
  停用 fwupd、ModemManager、avahi、cups、multipathd 及桌面用户服务；Wi-Fi 全关。
- 重启后预测最坏点：head 3.02 GiB，worker 4.48 GiB。

## 5. 图片与缓存

- 引擎补丁 0074 对含图请求关闭前缀缓存；0076 只缓存首张图之前的文本。上游 PR #189/#196 是根本修复（未合入）。
- 实际依靠 LLM-Portal 的上下文优化：把旧截图替换为稳定占位符 `[IMAGE_EVICTED: 会话第 N 张截图已移除，仅保留最近 K 张]`，
  前缀保持稳定，缓存可复用。tokyo 图片上限 8 / 保留 8，NAS 保留最近 8。
- vision sidecar 现有 256 MiB LRU（PR #206），同一张图重复出现时不再跑 ViT。

## 6. LLM-Portal 侧同期改动

- PR #208：用量页区分「已删除密钥」与「无效密钥」。
- PR #209：上下文优化策略为全量 Key（`*`）时显示「全量 Key」而不是「1 个 Key」。
- NAS 输出守护：`COMPAT_MAX_TOKENS_CAPS` 65536、`COMPAT_THINKING_BUDGETS` 16384。
- 网关侧安全加固（细节在私有仓库 LLM-Portal 的部署记录中）。

## 7. 4×479K 压测（调优后）

2026-12-16 19:41–19:57，gb10 空闲窗口，`execution/llm-profiles/20261215-tf-ds41-1214/bench/stress512k.py --streams 4 --tokens 500000`
（4 条互不相同、无缓存复用的长 prompt，同时发出），结果文件 x570 `/mnt/LLM/_logs/dsv41-1214/bench/stress-gb10-67f-p4-vistune-4x500k.{txt,json}`。

| 流 | prompt tokens | TTFT | 输出 | 控制标记 | 重复率 |
|---|---|---|---|---|---|
| 1 | 479,002 | 240 s | 44 tok，stop | 0 | 0.0 |
| 0 | 478,820 | 480 s | 89 tok，stop | 0 | 0.0 |
| 2 | 478,937 | 719 s | 66 tok，stop | 0 | 0.0 |
| 3 | 478,890 | 960 s | 46 tok，stop | 0 | 0.0 |

- 4/4 成功、4/4 输出正常（无 BOS/EOS 泄漏，无重复）；总时长 966 s，引擎与 vision 均未重启。
- prefill 按到达顺序串行，每条约 240 s（479K 上下文下约 2.0K tok/s），与上次 P3 3×479K 的每条 240 s 一致。
- 最低 MemAvailable：**head 2.43 GiB**（起点 4.04）、worker 5.52 GiB（起点 6.26）。worker 已不再紧张；
  head 因承载 vision，余量只比 memguard 软线 2.0 高 0.43 GiB。压测期间没有图片请求，所以 vision 只占常驻部分。
  如果实际负载里长上下文和大量图片同时出现，head 是下一个要盯的点：可选的办法是把 memguard 降到 1.8，或把 vision `mem_limit` 从 6g 降到 4g（需先实测图片峰值）。

## 8. 0081 含图前缀缓存（上游 PR #189）

### 起因（fulander 实测，12-16 20:18–20:35）

一条 8 张截图的长对话共 9 轮，每轮 prompt 236K–246K，引擎缓存命中每轮固定 28,752（= 第一张图之前的文本），
约 21 万 token 每轮重 prefill，首字延迟约 80–105 s。vision 侧 LRU 每轮 8/8 命中，不是瓶颈。0074/0076 的限制：缓存只到第一张图之前。

### 结果（gb10，`bench/imgcache_check.py`，2 张图 + 约 5 万 token 表格）

| 用例 | prompt | cached | 耗时 |
|---|---|---|---|
| T1 冷启动 | 50,991 | 0 | 21.2 s |
| T2 追加一问 | 51,018 | **50,976** | **0.4 s** |
| T2 原样重发 | 51,018 | 51,008 | 0.3 s |
| 反例：第二张换图 | 50,991 | 0（无跨图误命中） | 18.9 s |
| 纯文本对照 T2 | 50,610 | 50,592 | 0.4 s |

表格里的暗号 4 次都答对。

### 已知问题（与 0081 无关）

多张**纯色**测试图时，模型会把颜色混淆（红+蓝答成"紫色"或"蓝色,蓝色"），在"逗号分隔"类提问下还会重复输出。
fulander（无 0081 的旧镜像）上同样复现（`bench/twoimg.py`），所以是 1214 模型 / vision 本身的行为。真实截图对话里未观察到。

### 内存

重启后预测最坏点 head **2.40 GiB**（上次 3.02）/ worker 5.05 GiB（上次 4.48）；开机增长 head 3.41 GiB（上次 2.58）。
head 离 memguard 2.0 只剩 0.4 GiB。

### 22:50 memguard 事故与修复

- 22:50 在本镜像上跑 4×479K，约 4 分钟后 head MemAvailable 跌到 1.52 GiB，memguard 杀掉 rank 0（引擎 RSS 4.29 GiB）。
- 分析：0081 新增分配很小（每槽位一份 u32 key，479K token 约 1.9 MB），纯文本请求也不走 key 路径。
  主因是开机增长的随机波动（这次 3.41 GiB，上次 2.58；fulander 两次分别 3.12 / 3.81），加上 vision 在 head，余量不够；旧镜像碰上同样的开机也会挂。
- 修复：vision 移回 worker（`VISION_ON_WORKER=1`，compose 中 vision 服务挪到 `compose.worker*.yml`，`TF_DSV41_VISION_ADDR=192.168.192.198:18950`）；
  清理 head `/dev/shm` 中 9–10 月旧 PyTorch 容器遗留的 `psm_*`（340 MB）。worker 在关闭 fwupd 等服务后已有余量。
- 23:04 重启后预测最坏点：head **4.18 GiB** / worker **3.46 GiB**。

### 修复后复测（23:13–23:22）

- 含图缓存：追加轮 cached 50,928/50,967，首字 27.2 s → 0.4 s；反例换图 cached 0；暗号 4/4 正确（vision 经 CX7 正常）。
- 4×479K：4/4 完成、输出正常，0 控制标记，重复率 0；TTFT 241 / 481 / 721 / 963 s（prefill 串行，与之前一致）；
  最低 MemAvailable **head 4.61 GiB / worker 3.61 GiB**（起点 5.81 / 4.29），两边都在 memguard 2.0 之上 1.6 GiB 以上。

### 停服时间与教训（20:37–22:35，约 2 小时）

| 阶段 | 耗时 | 原因 |
|---|---|---|
| 第一次构建卡在 pip | 28 min | 构建缓存已被清空（`docker buildx du` 只剩 3.4 GB），未给构建配代理，PyPI 直连几乎不动 |
| 中断 / 误回滚 / 全代理构建失败 | 14 min | apt 经 mihomo 随机 502 |
| apt 直连 ports.ubuntu.com | 32 min | 约 100 KB/s |
| pip（代理 35 s）+ 拉源码 + 编译 | 21 min | 编译约 15 min，正常 |
| 拷镜像 + Triton AOT 资产 + 加载 | 23 min | 新 hash 需重新生成 |

下次：先在不停服时用代理把依赖层预构建进缓存（不吃内存），停服后只剩编译与 AOT；Ubuntu 源换国内 ports 镜像；停服前先 `docker buildx du` 确认缓存。
