# 2026-11-11 DS-V4.1-Flash-1017 配方采纳(DS41-1017 profile 先备后切)

状态:**已上线并验证**(2026-11-12:stock 组 12:35 激活,测试套件全绿、与官方发布值对表;
ablit 组 14:45 激活,JBB 拒答 0/100、GSM8K 78/80、CMMLU 69/80,现网 = ablit 组)。
正本记录:`execution/llm-profiles/20261111-tf-ds41-1017/PROFILE.md`(含两个组的完整结果表)。

## 上线过程中修的四个坑(复现要点)

1. **容器内 git fetch github 被墙**(`GnuTLS recv error (-110)` 打包中途 RST):代理 env
   不自动进 BuildKit——本地化 patch prepare.sh,把 `https_proxy` 等显式 `--build-arg` 传入
   docker build(预定义代理 arg 注入所有 RUN;git/curl 均认)。
2. **hf CLI 不在非交互 PATH**:config.sh 的"环境优先"恢复机制会还原 local.sh 对 PATH 的修改
   ——`sudo ln -sf ~/.local/bin/hf /usr/local/bin/hf`(连带修复 GLM 时代的同类告警)。
3. **worker 盘 95% 满**(rank1 权重文件需 >130G 空闲):定向删除无 profile 引用/可再获取的
   旧镜像(deepseek 2.9bpw 旧 kit 预构建双 tag、tensorfold-glm53:v0.5.0、dangling none、
   spark-glm53:v9、gb10-ds4-vllm:d1a-kvoffload、b12x-issue162,共 ~144G);**GLM 全部回滚
   tag 与 B12X/dspark/NVFP4 镜像原样保留**。教训:nju/daocloud 镜像源 tag 与 canonical 同
   Image ID,删除不省空间,先比 ID 再动手。
4. **compose 两处**:`[[ -f glob ]]` 不展开(改 `ls`);服务侧卷必须引用 top-level key(`hf:`)
   而非外部卷名。另有 RDMA 关键坑:**rank1 不给 `TF_RDMA_GID_INDEX` 会自选 gid 5**,与 head
   的 3 错配 → 双侧 VerbsFailed;GID 必须双 rank 同值(tf-rank.env)。

## 结论(checked 2026-11-11)

1. **新配方 = 同家族前代的成品形态**。我们 2026-09-17 部署过旧 vLLM 版 DS4.1-EXL3
   (`ds41-exl3` profile,worker 权重已归档 x570):prose c1 31.3 / c4 44.3 tok/s,
   prefill ladder 915 且因内存中断(795MB 余量)。新配方(MiaAI-Lab 官方,TensorFold
   原生 Zig 引擎 + 60+ zig patches,1017 checkpoint,EAQ v1 2.9bpw)公开数字:
   prose 单流 80.7 / 4 流 154.0,code 118.1/166.1,prefill ~2,100,479K needle 3/3。
   **2.5-3.5 倍差距 = 引擎换代 + checkpoint 换代叠加**,对照 BertholomusAI 早期 checkpoint
   参照(59.0/89.8,4 流 118.9)单流也 +32-36%。对现役 GLM v110:单流 +49%、4 流 +9%、
   prefill 持平。
2. **compose 化完成**(沿用 GLM v18 机制):head=tensorfold-native serve(:8890),
   worker=tf-dsv41-lanes 先起;/hf 经只读 NFS volume(head HF cache,/etc/exports 已配,
   nfs-kernel-server 已装),/engram + /rank-cache 为 worker 本地盘;memguard 双机;
   端口 8890、CONTEXT=524288、PARALLEL=4、MASTER_PORT=29620。互斥对偶已双向更新
   (gb10 23 个 profile + 工作区 17 个副本均注入本 profile 的 compose-down)。
3. **已知偏差**:双机不锁频(worker 无免密 sudo;两卡同为 3003 上限自由加速,等价);
   1017 checkpoint 的 EAQ v1 量化无 ppl/KL 公开,精度需自验。
4. **风险门禁(切换窗口执行)**:prepare/Zig 构建需安静 host(GLM v110 在跑时不做);
   激活后先跑 prefill ladder(9 月旧栈 >32k prefill 崩溃史,新栈必须重验)+ needle +
   性能对官方数字;512K 窗口下 head 余量官方实测 2.67GiB,贴着 memguard 底线。

## Portal 接入状态(2026-11-12,拓扑勘误版)

- **拓扑勘误(抓包实证)**:公网 URL(53288)实际路由 = 家宽 → **NAS(x570)本机 portal 栈**
  (litellm :4000 + console :8300,NAS 主机进程,NAS WG = 10.78.0.14,经 10.78 隧道到 gb10)。
  VPS 上另有 docker 化的一套(10.77 网,COMPAT_UPSTREAM 私网),公网流量不走它。
  NAS 上的 50 个容器只有监控 exporter——portal 是 NAS 主机进程,这就是"nasubuntu"叫法的来源。
- **上下文优化实测生效**(用户在 NAS console 打开):56,633 字符工具结果经 portal 到引擎
  = 1,821 tokens(直连同内容 11,986,-85%);bounded head+tail 8,192 字节档位精确吻合;
  尾部唯一标记存活、模型答对;头部亦保留(抓包含 "tool output line 0")。DS 组的图片历史
  裁剪同样在 NAS compat 生效(51 图探针 x-portal-images-pruned: 1)。
- VPS 栈上也注册过同名模型组(model_id dsv41-1017-gb10-home,api_base 10.77.0.11:8890,
  tags [dell,home],max_model_len 524288)——对公网路径无效但保留作 VPS 路径备用。
- **约定注意**:8890 单端口 = 哪个 profile 激活,哪个模型组在 portal 可用
  (DS41 激活期间 GLM 组上游 400;反向同理)。stock/ablit 不影响门户(同 SERVED_NAME)。
- **DS41 引擎已知缺口**:不支持 response_format/guided 结构化输出(400)——portal 上
  JSON 模式客户端对 DS 组需用纯 JSON 提示;图片数量上限无对外旋钮(仅引擎内部)。

- 配方 checkout:`gb10:~/project/dsv41-1017-tf`(local.sh 已本地化)
- profile:`gb10:~/project/LLM/profiles/20261111-tf-ds41-1017/` + 工作区 `execution/llm-profiles/20261111-tf-ds41-1017/`
- 下载:x570 `/mnt/LLM/hf-dl/`(aria2 输入清单 + `download-ds41-1017.sh` + `ds41-1017.status`)
- 搬运:`profiles/20261111-tf-ds41-1017/transfer-from-x570.sh`(落 HF cache + 校验 + Engram→worker)
- 镜像 pin:`tensorfold-dsv41:exl3-tp2-8a98ae503d85`(hash 8a98ae503d85,TF_REF fbbc971,INPUTS 59402086,KIT abe07c7d,Zig 0.17.0)

## Hermes 真实任务对照(2026-11-12,x570,同 3 任务冻结集)

DS41-1017(ablit)3/3 通过,总耗时 473s;介于 GLM(424s)与 DS0731(490s)之间;
API 轮次最少(19 次 vs GLM 30 / DS0731 26),引擎侧缓存命中 78%。
hermes 已迁 x570 且新版按 profile 隔离网关(parked gateway 拒绝新 profile),本运行在
现役 family-kitchen-helper profile 上临时注册 provider、结束后移除;详见
`execution/ds41-eval/results/hermes-real-tasks-ds411017/report.md`。
