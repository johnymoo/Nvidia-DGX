# mmastrac 栈 Phase 0 准备状态与 Phase 1 窗口步骤（2026-09-29）

研究背景：`2026-09-29-mmastrac-gx10-glm53-recipe-research.md`（同日）。
用户已确认：自用无 license 要求；"开炮" = Phase 0 全部执行，Phase 1 等窗口确认。

## Phase 0 状态：✅ 全部完成（2026-09-29 17:40 CST，含一次生产中断恢复）

| 项 | 状态 | 说明 |
|---|---|---|
| 权重下载 | ✅ | gb10 aria2c（16 连/文件 ×3 并发，峰值 ~14 MiB/s），190.4G 全 43 文件尺寸校验通过（对照 HF API manifest） |
| 权重同步 gb10-2 | ✅ | LAN rsync 276 MB/s（双机 LAN 实测），33 分片 + DFlash2 全到位；`PHASE0_WEIGHTS_SYNCED` |
| 镜像 spark-glm53:v9 | ✅ | gb10 构建成功（48.2G，含 verify-base.py 自检）；已 save/load 到 gb10-2 |
| 基础镜像获取 | ✅ | dockerproxy 镜像源大层卡死 → 自建 registry blob 直取通道（token+aria2c 16 连接经 LAN 代理 → OCI 布局 → 经典 tarball → docker load），~20 分钟拿到 9.4G 基础镜像 |
| mentat 0.17.0 集群 | ✅ | 两台 mentatd 运行中：1 island 2 节点，fabric 互探通过，head=.181；arm64 镜像（crane 默认拉 amd64 踩坑一次，--platform linux/arm64 解决） |
| compose/.env | ✅ | 两台：TP=2、HEAD_HOST=192.168.88.181、各自 MODEL/DFLASH 目录、SERVED_NAME=GLM-5.3-Flash-EXL3 |
| 磁盘终态 | ✅ | gb10 余 1.1T / gb10-2 余 434G |

### ⚠️ 事故记录：Phase 0 期间生产中断 ~1h20m（16:13–17:36）

- **根因**：16:13:54 全局 OOM 杀掉 B12X `VLLM::Worker_TP`（dmesg：anon-rss 3.8G
  但 file-rss 80G——统一内存下权重页被计入 RSS）。诱因 = 190G rsync 的页缓存
  冲击 + docker build nvcc 编译内存，叠加模型 ~110G 常驻。
- **恢复**：`start-nvfp4.sh` 一次拉起，17:36 :8890=200、KV 1,037,593 tok
  （2.08×@500k，与历史 boot 值一致）、冒烟通过，输出特征与事故前一致。
- **教训（Phase 1 前必读）**：**GB10 上跑满内存的推理栈与重量级主机操作
  （大文件 rsync / 镜像构建）互斥**。今后此类操作要么先停生产，要么限速
  （rsync --max-size 或 ionice 也不够，页缓存无法限制——**只能错峰**）。
  Phase 1 窗口内操作顺序天然安全（先停生产再做重活）。
- 遗留风险检查：gb10-2 的 B12X worker 容器同时消失（随 head worker 死亡），
  重启后已随栈恢复；mentatd 与 B12X 共存无冲突（已实证）。

### Phase 0 期间其他踩坑（已固化解法）

- HF resolve→xet CDN 重定向会令 aria2c 用哈希名落盘 → 输入清单必须 `out=` 钉文件名。
- dockerproxy.net / images.cloudlayer.icu 镜像源对大层会无限期挂起（8 层后停 40min+）
  → 基础镜像走"registry blob + token + aria2c 经代理"自建通道（~/oci-fetch 方案，
  已用毕删除，脚本模式记录于此）。
- crane pull 默认取 amd64；arm64 必须 `--platform linux/arm64`。
- 构建容器内 curl GitHub 直连超时 → `--build-arg HTTPS_PROXY=http://192.168.88.2:7890`
  （Docker 预定义 ARG，免改 Dockerfile）。
- `pkill -f` 在 ssh 远端会匹配自身命令行（本会话踩 2 次）→ 永远用显式 PID。

网络事实（2026-09-29 实查，两台对称）：
- LAN = enP7s7（gb10 .181 / gb10-2 .198，默认路由网关 192.168.88.1）
- fabric 根1 = enp1s0f0np0（192.168.192.181/.198，现网 B12X RoCE 同口）
- fabric 根2 = **enP2p1s0f0np0 UP 无地址**（双根硬件可行，Phase 0 未启用——保持与现网单口对齐，避免引入新变量）
- 端口 6379/6380/6381/6382/8002/8082 两台全空闲（现网仅 gb10:8890 在听）

上游新动向（影响小）：repo HEAD 前进到 5d3cca8（+TP=RING4、+TP=3、+#20
"draft 宽度随 batch 变化时保留 vLLM decode capture sizes"——与我们 B12X
capturesizes 发现同族，方向一致）。MENTAT 默认版本已是 **0.17.0**（README 的
0.14.0 过时）。

## Phase 1 验证窗口步骤（草案，等确认执行）

前置判据：`PHASE0_WEIGHTS_SYNCED` 存在 + v9 镜像在两台 + mentatd addr_tags 正确。

    # 1. 停现网（gb10）
    bash ~/glm53-nvfp4-eval/stop-nvfp4.sh
    # 2. 起 mentatd（两台各一）
    cd ~/project/mentat && docker compose -f mentatd.yaml up -d
    #    验证: curl -s localhost:6380/status | jq .addr_tags  → lan=88.x, rdma=192.x
    # 3. 起模型（两台）
    docker compose -f ~/project/glm-5.3-flash-4x-gx10/compose/glm53.yaml up -d
    #    首次 boot ~8min（写权重快照）；状态页 :8082 即时可读
    # 4. 冒烟
    bash ~/project/glm-5.3-flash-4x-gx10/smoketest/run.sh http://192.168.88.181:8002
    # 5. 门禁套件（直连 :8002）
    #    decode struct/prose c1、cc2-4 struct/prose、cc4-think、prefill 阶梯、
    #    视觉 6 题、count-200 确定性、menu47 对带、MML 500k 覆盖 + KV 池线
    # 6. 判定保留（建议线）：struct c1 ≥70、prefill 32k ≥2k、cc4 ≥119 不回退、
    #    视觉 6/6、menu47 入历史带（32/38 off ±2）
    # 7a. 保留：停 mentat 无关容器不动；LiteLLM 把 gb10:8890→gb10:8002；
    #     更新 03-core runbook + 台账
    # 7b. 回退：两台 compose down --timeout 60 → 确认容器全消 →
    #     bash ~/glm53-nvfp4-eval/start-nvfp4.sh（~2.5min 回生产）

注意：替换运行栈的操作顺序（上游教训）：先两台 down、确认 `docker ps -a |
grep glm53` 为空、再 up——同时全量重建会让新 rank 加入仍在拆除的 group，
卡死在 NCCL 初始化之后。首次请求会触发 kernel JIT 编译，预热一次再计时
（上游：code c4 首跑 127 vs 热身后 196 tok/s）。
