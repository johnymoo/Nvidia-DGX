# local overrides (gb10, 2026-10-03) -- mirrors glm53-miaai-tf-v06 (v1.3.2 profile), see AGENTS.md policy
WORKER=admin@192.168.88.198
FABRIC_PEER=192.168.192.198
MODEL_ID=Mia-AiLab/GLM-5.3-Flash-EXL3-TR3-4bpw
MODEL_REVISION=024db9f7e9871e8efdf21538ba55af7442be3cd5
DFLASH2_REVISION=7d74cdd881ed7e32c31175984a67823127b66cfe
PORT=8890
HF_HUB_OFFLINE=1
# distinct image tag: v06 (v1.3.2 + local 0054) also builds tensorfold-glm53:v0.6.0 -- never overwrite it
IMAGE=tensorfold-glm53:v0.6.0-miav15
PARALLEL=8
