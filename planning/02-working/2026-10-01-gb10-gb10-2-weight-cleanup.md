# gb10 / gb10-2 Non-GLM-5.3-Flash Weight Cleanup (2026-10-01)

Evidence date: 2026-10-01. Authorized by Chris in session: "把 gb10/gb10-2 上面
非 glm-5.3-flash 的权重都删了" + item-by-item confirmation of groups
B/C/E + GLM-ASR-Nano + "GLM NVFP4 只保留 profile 里面有记录的那个版本".
NAS = `x570:/mnt/LLM` (8.4T free at execution time).

## Result

| host | `/` before | `/` after |
|---|---|---|
| gb10 | 2.8T used, 675G avail (81%) | 1.3T used, **2.2T avail (37%)** |
| gb10-2 | 1.7T used, **19G avail (99%)** | 1.1T used, **695G avail (61%)** |

## Kept (GLM-5.3-Flash family)

Both hosts unless noted:

- `~/models/hf-nvfp4` (175G) — HF cache of
  **local-inference-lab/GLM-5.3-Flash-NVFP4-Spark** rev a608241: THE
  profile-recorded version (ACTIVE profile 20260927T1515-nvfp4-capturesizes,
  `start-nvfp4.sh` fallback, `HF_HOME` points here). Backup:
  `x570:/mnt/LLM/glm-nvfp4/`.
- `~/models/glm53-dflash2` (2.2G) + hub `incoai/GLM-5.3-Flash-DFlash2`
  (4.4G) — DFlash2 drafter, live (`DRAFTER` env of glm53-tf-r0/r1).
- hub `Mia-AiLab/GLM-5.3-Flash-EXL3-TR3-4bpw` (164G) — live
  `MODEL_PATH` of the running glm53-tf-r0/r1 containers.
- hub `neko-legends/GLM-5.3-Flash-Uncensored-EXL3` (164G, gb10 only after
  today — see "External deletion" below; NAS backup
  `/mnt/LLM/GLM-5.3-Flash-Uncensored-EXL3`).
- hub `kernels-community/flash-attn3` (785M, kernel not weights),
  `~/.cache/glm53-tf` (202G/126G, live container caches).
- gb10 `~/models` leftovers NOT on the approved list, left in place
  (~1.9G): `clip/ vae/ flux-fp8-git/ qwen-image-temp/` + scripts
  (`dl-glm53-nvidia.*`, `phase0-watch.*`, `nvfp4-manifest.txt`).

## Deleted

All sizes are `du` approximations. "NAS" = pre-existing verified backup on
x570; "HF" = public repo re-downloadable through the LAN proxy (HTTP 200
verified 2026-10-01).

### gb10 (/home/chriswang)

| Path | Size | Restore |
|---|---|---|
| `dsv41-eval/.../EXL3-2x-DGX-Sparks/model` | 197G | NAS `gb10-archive/coolbho3k-3bpw/DeepSeek-V4.1-Flash-EXL3-3bpw` |
| `dsv41-eval/.../engram-src` (DS V4.1 bf16 shards 47-48) | 190G | HF `deepseek-ai/DeepSeek-V4.1-Flash` |
| `~/.cache/vllm-dsv41-flash-exl3` | ~190G | cache, regenerable |
| hub `webbrain-one/DeepSeek-V4-Flash-0731-Vision-NVFP4` | 165G | HF (public) |
| hub `deepseek-ai/DeepSeek-V4-Flash-Vision-Exp` | 157G | HF (public) |
| `models/glm53-nvfp4-nvidia` | 191G | HF `nvidia/GLM-5.3-Flash-NVFP4` (= same build, see 09-29 research doc) |
| hub `LibertAIDAI/GLM-5.3-Flash-NVFP4` | 182G | HF (public; known ModelOpt token-corruption issue, see 01-raw README) |
| `minimax-h3/{models,.downloads}` | 63G | NAS `gb10-2-archive/minimax-h3-models` (superset) |
| `models/Qwen3.6-35B-A3B-FP8` | 35G | HF `Qwen/Qwen3.6-35B-A3B-FP8` |
| `models/SenseNova-U1-8B-MoT-SFT` | 33G | HF `sensenova/SenseNova-U1-8B-MoT-SFT` |
| `models/qwen-image-ms` | 55G | ModelScope Qwen-Image (omitted from checklist by mistake; public) |
| `models/qwen35-35b` | 29G | HF `Qwen/Qwen3.5-35B-A3B` |
| `models/CogVideoX1.5-5B` (root-owned, docker rm) | 29G | HF `THUDM/CogVideoX1.5-5B` |
| `models/Qwen` (Qwen3.5-4B + 9B) | 27G | HF (public); 9B also NAS `/mnt/LLM/Qwen3.5-9B` |
| `models/Qwen3.6-35B-A3B-NVFP4` | 24G | HF `nvidia/Qwen3.6-35B-A3B-NVFP4` |
| `models/unsloth-Qwen3.6-27B-NVFP4` | 22G | HF `unsloth/Qwen3.6-27B-NVFP4` |
| `models/qwen36-q4ks` | 22G | HF unsloth GGUF UD-Q4_K_S |
| `models/nvidia-Qwen3.6-27B-NVFP4` | 22G | HF `nvidia/Qwen3.6-27B-NVFP4` |
| `/home/models/Qwen3-32B-FP4` (root-owned, docker rm) | 20G | HF nvidia FP4; `:8004` is a pure proxy → `x570:18001`, no local consumer |
| `models/text_encoders` | 15G | HF/ComfyUI public encoders |
| `models/Wan2.1-T2V-1.3B` | 17G | NAS `/mnt/LLM/Qwen/Wan2.1-T2V-1.3B` (superset) |
| `models/qwen-image-edit-lfs` + `qwen-image-lfs` | 22G | HF Qwen-Image (public) |
| `models/Qwen3.5-2B-new` | 4.3G | HF (public) |
| hub `zai-org/GLM-ASR-Nano-2512` | 4.3G | HF (public), user-approved |
| `models/xet` + tiny caches + 13 hub 12K stubs | ~10G | cache |
| `models/loras` | 1.3G | **backed up first**: `x570:/mnt/LLM/gb10-archive/loras/` (md5 verified, see its README) |

### gb10-2 (/home/admin)

| Path | Size | Restore |
|---|---|---|
| hub `deepseek-ai/DeepSeek-V4-Flash-Vision-Exp` | 157G | HF (public) |
| `models/glm53-nvfp4-nvidia` | 191G | HF `nvidia/GLM-5.3-Flash-NVFP4` |
| `~/.cache/llama.cpp` (rpc buffers, root-owned → docker rm) | 89G | cache; NAS `gb10-2-archive/llama.cpp-cache` |
| `model/DeepSeek-V4-Flash-0731-GGUF` | 63M | NAS `gb10-archive/DeepSeek-V4-Flash-0731-GGUF` |
| `~/.cache/vllm-dsv41-flash-exl3` leftovers | small | cache |

Root-owned leftovers (docker-written vllm/llama caches) were removed via
one-shot `docker run --entrypoint rm` using host-local images (no sudo,
no new images pulled).

## External deletion observed (not ours)

Between the first inventory and the first deletion pass, ~240G vanished from
gb10-2 `~/.cache` outside this session — including hub
`neko-legends/GLM-5.3-Flash-Uncensored-EXL3` (164G, NAS backup exists). No
crontab on gb10-2. Likely a concurrent session/process; recorded here for
the evidence chain. gb10's copy of neko was untouched and is kept.

## Same-day restore: worker uncensored EXL3 (Chris request)

Requirement: after the cleanup, switching profiles to the abliterated
(Uncensored EXL3) stack must start immediately — weights + tf `prepared`
must already be on the worker.

State found: head (gb10) holds both — hub snapshot
`models--neko-legends--GLM-5.3-Flash-Uncensored-EXL3/snapshots/07135ec082f8f11f7a71e4244a4e5167a0f96277/`
(164G, real files) and `~/.cache/glm53-tf/prepared/neko-legends--GLM-5.3-Flash-Uncensored-EXL3-07135ec082f8`
(77G, generated 2026-10-01 17:20). Worker had neither (external morning
deletion). x570 `/mnt/LLM/GLM-5.3-Flash-Uncensored-EXL3` is a flat-weights
copy of the same revision (no prepared).

Action: detached rsync gb10→gb10-2 (script `/tmp/restore-uncensored.sh`,
log `/tmp/restore-uncensored.log` on gb10). Rerouted mid-flight to the
ConnectX-7 fabric per Chris (gb10 `enp1s0f0np0` 192.168.192.181 ↔ worker
`192.168.192.198`, ~276 MB/s, ~0.1 ms RTT) — now the standing head↔worker
transfer path, recorded in AGENTS.md. Worker targets:
`~/.cache/huggingface/hub/models--neko-legends--GLM-5.3-Flash-Uncensored-EXL3`
(164G) and `~/.cache/glm53-tf/prepared/neko-legends--...-07135ec082f8` (77G),
admin-owned world-readable (container reads as root). Profile switching to
an uncensored MODEL_PATH needs no download/prepare step afterwards.

Same-day NAS backups (gb10→x570, LAN): tf prepared (77G) →
`/mnt/LLM/glm53-tf-prepared/neko-legends--...-07135ec082f8/` (first attempt
failed rc=11: Synology rsync only creates the leaf dir, parent
`glm53-tf-prepared/` had to be pre-created); profile mechanism
`gb10:~/project/LLM` (2.4M) → `/mnt/LLM/gb10-archive/project-LLM-20261001/`;
`gb10:~/glm53-nvfp4-eval` (start/stop/status-nvfp4.sh + recipes, 6.2M) →
`/mnt/LLM/gb10-archive/glm53-nvfp4-eval-20261001/`. Uncensored flat weights
were already on NAS at `/mnt/LLM/GLM-5.3-Flash-Uncensored-EXL3` (same rev,
synced 2026-10-01 morning), so no re-copy.

- Running services untouched: `glm53-tf-r0/r1` (Mia EXL3 + DFlash2),
  `qwen36-8004-proxy` (forwards to `x570:18001`), mentatd, exporters.
- `start-nvfp4.sh` fallback unaffected (`hf-nvfp4` kept).
- One live config reference now dangling: gb10
  `~/project/glm-5.3-flash-4x-gx10/compose/.env` points at the deleted
  local `models/glm53-nvfp4-nvidia`. That project was not running; if
  reactivated, re-download `nvidia/GLM-5.3-Flash-NVFP4` or repoint the env.
- Supersedes the 2026-09-21 retention decision to keep the LibertAIDAI and
  nvidia NVFP4 copies (see note added to that doc).
