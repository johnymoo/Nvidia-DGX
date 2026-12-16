# 2026-10-06 TF-MiaAI v1.8 升级 + 启动机制切换 docker compose

状态:**已上线**(ACTIVE = 20261006-tf-miaai-v18,2026-10-06 21:48,gb10)。
正本记录:`execution/llm-profiles/20261006-tf-miaai-v18/PROFILE.md`。

## 结论(checked 2026-10-06,gb10 实测)

1. **上游有更新**:现网 v1.7(`eba1a32`)之后,MiaAI-Lab/GLM-5.3-Flash-EXL3-2x-DGX-Sparks-TensorFold
   发了 v1.7.1(patch 0077 修 #75 agent kept-cap 重读)与 v1.8(0078 修 `_take_over`
   双卡 NV_ERR_NO_MEMORY OOM;0079-0083 图片缓存/引用标记/429/准入/断连释放)。
   main = `33b50fd`,共 22 commits。已并行 checkout `~/project/glm53-miaai-tf-v18` 升级。
2. **启动机制按用户要求改为 docker compose**:上游 start.sh/stop.sh 不再用于启动,
   换成 profile 自有编排(compose.head/worker.yml + tf-rank.env + compose-up/down.sh),
   容器配置逐项固化自现网 v17 容器实测并 diff 校验一致;`container_name` 保持
   `glm53-flash-tf`,老 profile 的 stop.sh 兜底仍可停它;20 个旧 profile 的互斥停止
   列表已对偶插入 v18 compose-down(gb10)+ 14 个工作区副本。
   上游脚本仅保留:prepare.sh(镜像构建/权重校验,非启动)+ upstream-ref/ 参考副本。
3. **验证电池全绿**(THINKING=0 口径,vs v17 同口径):decode 54.3 vs 53.8 tok/s 持平;
   cc8 暖 284 vs 281;cc4 140.8 vs 124.8;61k 冷 29.97s vs 31.4s;0090 usage chunk
   cached=448 逐字同;0077 探针 PASS(kept-cap 满后新会话 TTFT 0.29s vs 冷 0.93s——
   v1.7 在此场景会整段重读,为本次升级核心收益);008 OOM 修复属稳定性收益待长挂观察。
4. **两处非回归差异已归档**:0054 A3"FAIL"实为 0079 图片缓存的预期行为变化
   (0.12s/cached=4032 vs v17 2.24s/重填,输出正确);v14_features P2 同 v17
   (THINKING=0 无 reasoning,检查前提不成立)。

## 运维要点

- 启停只走 profile:`active-profile.sh`(内部 compose-up.sh/compose-down.sh)。
- compose-up 内置 #36 SPLIT 重试(原样一次→SPLIT=0)与窗口 refit;本次首启未触发
  (284s 一次就绪)。
- 镜像链:`miav18` (19ef9553, e7ffa71d01ac) 保留 `miav17`/`miav15` 作回滚 tag;
  v18 checkout 的 prepare.sh 可重复跑(离线优先)。
- 回滚:`bash ~/project/LLM/profiles/20261005-tf-miaai-v17-ablit/active-profile.sh`(零下载零构建)。
