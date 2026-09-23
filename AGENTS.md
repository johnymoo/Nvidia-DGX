# GB10 DeepSeek Deployment Workspace

## Mission

Deploy and verify `DeepSeek-V4-Flash-0731` across two NVIDIA GB10 / DGX Spark
hosts. Preserve enough evidence that another engineer can reproduce, operate,
and troubleshoot the deployment.

## Hosts

Use the exact lowercase SSH aliases from `~/.ssh/config`:

- `gb10`: head candidate, `chriswang@192.168.88.181`
- `gb10-2`: worker candidate, `admin@192.168.88.198`

Do not store credentials, private keys, tokens, or sudo passwords in this
workspace. Treat existing services on either host as user workloads. Inventory
and preserve them unless the user explicitly authorizes replacement.

## Model Download Proxy (policy 2026-09-19)

All model weight / large artifact downloads on `gb10` and `gb10-2` go through
the LAN proxy at `192.168.88.2`:

- HTTP proxy: `http://192.168.88.2:7890` (primary; works for
  `http_proxy`/`https_proxy`, curl, hf CLI, git).
- SOCKS5: `socks5://192.168.88.2:7891` (equivalent route; needs SOCKS
  support in the client, e.g. curl `--socks5-hostname` or
  `requests[socks]`).
- Single-connection throughput fluctuates roughly 0.2–2.6 MB/s with the
  upstream node, so download big weights with a multi-connection tool
  (aria2c, `hf_transfer`, or parallel ranged curls) and re-run on stall
  before suspecting the proxy.
- Never commit proxy credentials or private keys to this workspace.

Superseded (2026-09-19): the gb10-local stack — `sing-box.service`,
`xray.service` (10808/10809), and the dedicated `c36s801` xray instance on
`127.0.0.1:10810` — is stopped and disabled (services stay off across
reboots). To restore it, see
`planning/02-working/2026-09-19-gb10-service-trim.md`. The older
`192.168.88.109:1087` Mac V2rayU route remains deprecated (throttled).

## Eval Agent (policy 2026-09-21)

评测默认 agent 用 pi agent,不要用 codex 跑评测。gb10 上有一个 2026-09-03 遗留的
codex app-server 守护(孤儿进程,unix socket `~/.codex/app-server-control/`,无
自启单元,重启即消失);清理它之前先确认没有评测链挂在上面。

## Information Flow

- `planning/01-raw`: upstream repositories, raw captures, papers, and unvetted
  research. Contents are Git-ignored except for its README.
- `planning/02-working`: checked observations, experiments, alternatives, and
  preliminary conclusions usable by implementation work.
- `planning/03-core`: current, directly executable runbooks, configuration
  contracts, recovery steps, and verified acceptance evidence.
- `execution`: project-owned scripts and small configuration templates used to
  perform or verify the deployment. Never commit secrets.

Promote information only after checking it against the live hosts or a cited
upstream source. When live state changes, update the evidence date and mark old
conclusions as superseded instead of silently rewriting history.

## Deployment Acceptance

A deployment is complete only when:

1. both hosts participate in the same distributed inference process;
2. the head exposes an OpenAI-compatible API;
3. model identity and runtime configuration match the intended 0731 checkpoint;
4. deterministic generation, concurrent requests, and a bounded soak test pass;
5. logs show both ranks and no fatal NCCL, CUDA, OOM, or worker-loss errors;
6. start, status, stop, rollback, and recovery commands are recorded in
   `planning/03-core`.
