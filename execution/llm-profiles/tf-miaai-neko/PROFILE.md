# Profile: tf-miaai-neko(MiaAI TensorFold 配方 + neko-legends abliterated 权重)

- 上游配方:github.com/MiaAI-Lab/GLM-5.3-Flash-EXL3-2x-DGX-Sparks-TensorFold
  (TF v0.5.0 + 53 patches,GHCR 预构建镜像 v0.5.0-cb7c56f7f921)
- 权重:neko-legends/GLM-5.3-Flash-Uncensored-EXL3 @ 07135ec0(abliterated,上游
  TensorFold receipt 权重;**MiaAI 配方未在其上验证过,本 profile 即验证载体**)
- drafter:DFlash2 @ 7d74cdd(与现网一致;对 base 训练,配 neko 的 think 档预期偏慢)
- 端口:**8890(与 tf-jayleaton-prod 同口互斥)**;PARALLEL=4、DENSE=q4、KV_POOL_GIB=11
- 部署:gb10:~/project/glm53-miaai-tf;local.sh = neko 组合覆盖
  (MODEL_ID/MODEL_REVISION/DFLASH2_REVISION/PORT,见 files/local.sh)
- 激活:gb10:~/project/LLM/profiles/20261001-tf-miaai-neko/active-profile.sh
  (互斥停全部 → start.sh 自动 prepare/起栈 → :8890 校验 → 记 ACTIVE)
- 回滚对偶:20261001-tf-jayleaton-prod(现网生产配方)
- 首启注意:gb10 docker daemon 已配 88.75:10808 代理(GHCR 拉取);worker 无代理,
  prepare 会自动走 docker save | ssh load 从 head 传输
