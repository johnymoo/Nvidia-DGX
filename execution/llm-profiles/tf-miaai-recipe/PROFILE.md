# Profile: tf-miaai-recipe(MiaAI-Lab TensorFold 配方)

上游:github.com/MiaAI-Lab/GLM-5.3-Flash-EXL3-2x-DGX-Sparks-TensorFold(Apache-2.0)
部署位置:gb10:~/project/glm53-miaai-tf;API **:8890(与现网 jayleaton TF 栈同口,互斥运行)**

## 配方要点(vs 现网 tf-cutover/jayleaton)

- 引擎:TensorFold v0.5.0 + 53 个自研 patch(现网:TF 0.3.4 + 71 patches,ashhart 子模块)
- 权重:同 Mia-AiLab TR3-4bpw;我们的覆盖 = MODEL_REVISION=024db9f7(现网快照)、
  DFLASH2_REVISION=7d74cdd(现网 drafter)→ 零下载,纯引擎/配置对比
- 差异化参数:PARALLEL=4(现网 BATCH=6)、DENSE=q4 运行时、KV_POOL_GIB=11(共享池
  ~2.68M tok)、MEMORY_RESERVE_GIB=14.5、copy drafts(≤15/轮)、PORT=8890(覆盖默认 8888)
- 镜像:GHCR 预构建 v0.5.0-cb7c56f7f921(digest pin,见 config.sh)
- 上游声称:prose c1 60.4、cc4 struct 227.9、prefill 1.6-2.0k、GSM8K 98.0(协议不同)

## 本 profile 的文件

- `files/local.sh` → 安装到 gb10:~/project/glm53-miaai-tf/scripts/local.sh(本机参数,不入 git)
- `active-profile.sh` → 安装到 gb10:~/project/LLM/profiles/20261001-tf-miaai-recipe/
  (互斥:停 NVFP4(jayleaton serve.sh)→ 起 MiaAI start.sh → 校验 :8890 → 记 ACTIVE)
- 对偶 profile:20261001-tf-jayleaton-prod(现网配方回滚目标)

## 判据(与权重 A/B 同口径)

portal 同套件 9 腿×3 + prefill 阶梯 + canary;同权重同 drafter → 精度应无差
(引擎数值路径不同可致贪心微差,跑 exact canary 对照);perf 差 ≥10% 才有意义。
