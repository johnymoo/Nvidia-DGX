# fulander → vps-tencent-tokyo LLM-Portal 接入工具（2026-12-16）

将 `fulander-gb10-header` / `fulander-gb10-worker`（DeepSeek-V4.1-Flash-1214 TP2，`:8890`）
接入 `vps-tencent-tokyo`（`43.167.173.46`）上的 private-llm LLM-Portal，对外模型名
**`FA-DeepSeek-V4.1-Flash-1214`**。不改动 `gb10` / `gb10-2`。

## 文件

| 文件 | 作用 | 运行位置 |
|---|---|---|
| `onboard-site.sh` | 生成/复用本机 WG 密钥 → `/onboard/register` → 写 `/etc/wireguard/wg0.conf`（MTU 1280）→ 配置 BBR/fq sysctl → 启用 `wg-quick@wg0` → 自检 ping 与 `:8890` → `/onboard/confirm` 自动创建 LiteLLM deployment | `fulander-gb10-header` |
| `node-agent/adapter.py` | TensorFold Zig `:8890/metrics` → `:8891/metrics`（映射为 console 约定的 `vllm:*` / `llamacpp:*` 指标；与 `gb10` 同源） | `fulander-gb10-header`（user systemd） |
| `node-agent/llm-metrics-adapter.service` | `llm-metrics-adapter` 用户级 systemd 单元（需 `loginctl enable-linger fulander`） | `fulander-gb10-header` |
| `node-agent/docker-compose.yml` | `vmagent`（remote_write → `http://10.77.0.1:8428/api/v1/write`）+ `dcgm-exporter`（`127.0.0.1:9400`，`GOMEMLIMIT=128MiB`） | `fulander-gb10-header` |
| `node-agent/prometheus.yml` | 5s 抓取 `:8891`（llm）与 `:9400`（dcgm），附加 `site=fulander`、`instance=fulander-head` | `fulander-gb10-header` |
| `node-agent/install-node-agent.sh` | 幂等安装上述 adapter + 用户服务 + `~/private-llm-node-agent` compose 栈 | `fulander-gb10-header` |
| `verify-portal-e2e.sh` | 端到端验收：WG 隧道、LiteLLM 直连、compat OpenAI/Anthropic 输出守护、公网 HTTPS、4 路并发（只从 VPS `.env` 内存读取 master key，不打印密钥） | `vps-tencent-tokyo` |

## 使用

1. 站点接入（token 通过 stdin 传入，15 分钟有效，不进命令行参数或磁盘）：

   ```bash
   scp onboard-site.sh fulander-gb10-header:fulander-bootstrap/onboard-site.sh
   TOKEN="$(ssh vps-tencent-tokyo '
     set -a; . ~/docker/LLM-Portal/.env; set +a
     curl -fsS -X POST http://127.0.0.1:8100/onboard/admin/tokens \
       -H "content-type: application/json" -H "x-admin-token: $ONBOARD_ADMIN_TOKEN" \
       -d "{\"site\":\"fulander-head\",\"models\":[{\"name\":\"FA-DeepSeek-V4.1-Flash-1214\",\"port\":8890,\"upstream_model\":\"DeepSeek-V4.1-Flash-1214\"}],\"groups\":[\"dell\",\"home\"]}" \
       | python3 -c "import json,sys; print(json.load(sys.stdin)[\"token\"])"
   ')"
   printf '%s\n' "$TOKEN" | ssh fulander-gb10-header \
     'IFS= read -r PORTAL_TOKEN; export PORTAL_TOKEN; bash ~/fulander-bootstrap/onboard-site.sh'
   unset TOKEN
   ```

2. 指标栈（Docker Hub 直连不通时，可从 `gb10` 只读导出镜像经 LAN 灌入：`docker save … | ssh fulander-gb10-header docker load`）：

   ```bash
   scp node-agent/* fulander-gb10-header:fulander-bootstrap/node-agent/
   ssh fulander-gb10-header 'bash ~/fulander-bootstrap/node-agent/install-node-agent.sh'
   ```

3. VPS compat 输出守护（`~/docker/LLM-Portal/.env`，改后重建 compat；若 `litellm`/`compat` 容器 IP 变化导致 nginx 502，执行 `docker exec nginx-sub2api nginx -s reload`）：

   ```dotenv
   COMPAT_MAX_TOKENS_CAPS=DeepSeek-V4.1-Flash-1017:65536,FA-DeepSeek-V4.1-Flash-1214:65536
   COMPAT_THINKING_BUDGETS=DeepSeek-V4.1-Flash-1017:16384,FA-DeepSeek-V4.1-Flash-1214:16384
   ```

4. 验收：

   ```bash
   scp verify-portal-e2e.sh vps-tencent-tokyo:/tmp/verify-fulander-portal-e2e.sh
   ssh vps-tencent-tokyo 'bash /tmp/verify-fulander-portal-e2e.sh; rc=$?; rm -f /tmp/verify-fulander-portal-e2e.sh; exit $rc'
   ```

证据与回滚步骤见 `planning/03-core/12-fulander-gb10-runbook.md` 与
`planning/02-working/2026-12-16-fulander-portal-onboarding.md`。
