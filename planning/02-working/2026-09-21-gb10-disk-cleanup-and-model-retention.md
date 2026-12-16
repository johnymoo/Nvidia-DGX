# gb10 Disk Cleanup and Model Retention (2026-09-21)

> **Partially superseded 2026-10-01**: the GLM NVFP4 redundancy decision
> below (keep LibertAIDAI + nvidia copies) was reversed by Chris — only the
> profile-recorded `local-inference-lab/GLM-5.3-Flash-NVFP4-Spark`
> (`~/models/hf-nvfp4`) is kept now; both other NVFP4 copies were deleted
> (public on HF). See
> `2026-10-01-gb10-gb10-2-weight-cleanup.md` for the full manifest.

Evidence date: 2026-09-21, host `gb10` (192.168.88.181). Inventory was
read-only (`df`, `du`, `docker ps/inspect`, `journalctl --disk-usage`);
deletions were authorized item-by-item the same day. "NAS" below is the
`x570:/mnt/LLM` mount (Synology NFS `192.168.10.20:/volume5/LLM`, 9.5T free).

## Result

| | start (13:30) | end (15:00) |
|---|---|---|
| `/` used | 2.9T (83%) | 2.1T (62%) |
| `/` available | 598G | 1.4T |

The NVFP4 download (below) kept writing throughout, so gross space freed is
larger than the net delta (~800G).

## Deleted

| Path | Size | Backup |
|---|---|---|
| `~/.cache/llama.cpp/rpc/` | 80G | none (regenerable Aug Unsloth RPC cache, no process using it) |
| `/home/images/{trtllm-1.2.0rc0-arm64.tar, ollama_arm_0.12.11.tar.gz, maxkb_arm_v2.3.1.tar.gz}` | 34G | none (2025-11 installers, re-downloadable) |
| journald vacuum to 1G | 2.9G | n/a |
| `~/models/{nemotron-super-modelscope, NVIDIA-Nemotron-3-Super-120B-A12B-NVFP4, ggml-nemotron-super, Nemotron-3-Nano-Omni, Nemotron-3-Super-120B-GGUF}` | ~240G | none (re-downloadable from HF/ModelScope) |
| `~/models/models--openai--gpt-oss-120b` | 122G | none (superseded era) |
| `~/models/gguf/` + `/opt/llama.cpp/models/Qwen3.5-35B-A3B-UD-Q4_K_XL.gguf` | 45G | none (Mar 2026 llama.cpp test models) |
| `~/model/DeepSeek-V4-Flash-0731-GGUF/` | 155G | NAS, verified (below) |
| `~/model/DeepSeek-V4-Flash-0731/` (bf16 master) | 156G | NAS copy verified, not re-transferred (below) |
| `~/model/DeepSeek-V4-Flash-DSpark/` | 888M | NAS, verified (below) |

## NAS backups and verification

- `/mnt/LLM/gb10-archive/DeepSeek-V4-Flash-0731-GGUF/` — rsync from gb10 on
  2026-09-21 (via x570 pull, ~270MB/s). All 7 payload files byte-identical by
  size list; sha256 match on `dspark-DeepSeek-V4-Flash-0731-Q8_0.gguf` and
  `UD-Q4_K_XL/...-00001-of-00005.gguf`.
- `/mnt/LLM/gb10-2-archive/DeepSeek-V4-Flash-0731/` — pre-existing 2026-08-05
  bf16 archive; verified today against gb10's copy before deletion: 76 files
  size-identical, sha256 match on shards 00001 and 00024.
- `/mnt/LLM/gb10-archive/DeepSeek-V4-Flash-DSpark/` — rsync 2026-09-21; 17
  payload files size-identical. rsync reported cosmetic `chgrp` errors on NFS
  (idmap squash); data verified by list compare.

## Model retention on gb10 (directive 2026-09-21)

gb10 keeps these large model caches only:

- DS Flash-Vision-Exp: `~/.cache/huggingface/hub/models--deepseek-ai--DeepSeek-V4-Flash-Vision-Exp` (~157G)
- GLM-5.3-EXL3: `~/.cache/huggingface/hub/models--Mia-AiLab--GLM-5.3-Flash-EXL3-TR3-4bpw` (~164G)
- GLM-5.3 (downloading at time of writing): `local-inference-lab/GLM-5.3-Flash-NVFP4-Spark`
  → `~/models/hf-nvfp4/` via the `nvfp4-hf-download` container through the LAN
  proxy. 124G of ~180G present at 15:00; do not interrupt.

Protected services untouched: `qwen36-8004-proxy` (+ `~/models/Qwen3.6-35B-A3B-FP8`),
`pdf2md`, `tradingagents-ashare` images.

Consequence left open: two other large hub caches are still on disk and are
outside the retention list above —
`models--webbrain-one--DeepSeek-V4-Flash-0731-Vision-NVFP4` (~165G) and
`models--LibertAIDAI--GLM-5.3-Flash-NVFP4` (~182G). Deleting them would free
~347G more once confirmed.

## Deliberately kept (phase work / evidence)

- `~/.cache/vllm-dsv41-flash-exl3/engram-src/` + `~/dsv41-eval/.../engram-src/`
  hardlink pair (~190G unique) and `~/dsv41-eval/.../model/` (DS EXL3 2.9bpw,
  197G) — phase-b / EXL3 campaign state; the pair only frees space if both
  copies are removed.
- `~/gb10-ds4/kv-offload-tier/` (51G offload store) and `~/gb10-ds4/artifacts/`
  (47G acceptance evidence) — current branch work per deployment acceptance
  requirements.
- `~/minimax-h3/` (63G; `models/` and `.downloads/hf` are hardlink-deduped, so
  removing one side frees nothing).
- Docker unused images (~53G reclaimable per `docker system df`), including
  `gb10-ds4-vllm:d1a-kvoffload` built for the current branch.

## Superseded notes

- `planning/03-core/01-pre-link-preparation.md` still references the local
  GGUF path for the Unsloth phase; that path now only exists on the NAS
  (restore before rerunning). A dated note was added there.
- The 2026-09-04 cluster audit predates this cleanup; its disk/model state is
  historical.
