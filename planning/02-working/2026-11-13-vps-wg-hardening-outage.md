# 2026-11-13 VPS 安全加固误伤 WG 隧道 → portal 429(已修复)

## 事故链

1. VPS(43.167.173.46,hub = 10.77.0.1)今日 ~09:55-10:04 做安全加固:PAM 四件套重写、
   unattended-upgrades 配置加 timestamp 备份、**ufw + fail2ban 启用**、root SSH 禁用,
   并把 WG hub 迁入 docker 容器 `private-llm-wireguard`(net=host,bind
   `/etc/wireguard/wg0.conf`,journal 10:06-10:08 wg0 两次 UP/DOWN)。
2. 迁移用的 `wg0.conf` 只有 Interface 段(123 字节)——**三个 peer 全部丢失**。内核对
   未匹配 peer 的握手静默丢弃 → gb10 keepalive(25s)3.7 小时无回应(ufw 的 51820/udp
   allow 规则其实在,不是防火墙拦)。
3. 影响:VPS portal(litellm → 10.77.0.11:8890)全断;恰好 DS41 引擎当时被探针占道,
   一个真实请求超时 → litellm `allowed_fails:1` 单次熔断 60s → 用户看到
   `429 No deployments available ... cooldown_list=['dsv41-1017-gb10-home']`。
   NAS 路径(wg1,10.78,hub 192.168.88.22)全程健康。

## 修复(2026-11-13 13:5x)

- 从 9 月备份 `/etc/wireguard/wg0.conf.bak-gb10-worker-20260913082006` 恢复 3 个 peer
  (gb10 10.77.0.11 / dell 10.77.0.14 / m2s2NASUbuntuVM 10.77.0.13)进现役
  `/etc/wireguard/wg0.conf`(Interface 私钥未变,与 gb10 期望的 hub 公钥 m55/so/… 一致)。
- `docker restart private-llm-wireguard` → gb10 / NAS VM 秒级重新握手。
- 验证:双向 ping ~36ms;VPS litellm :4000 端到端请求正常(OK,usage 计量正常);429 消失。

## 教训 / 待办

- **容器化迁移配置不完整**:换运行形态(裸机 → 容器)时逐段核对配置文件,不只拷 Interface。
  现 peer 正本 = 9 月备份;建议把 peer 清单纳入 portal 仓库或备份机制,避免再次只能靠
  `.bak-*` 考古。
- **litellm 单 deployment 熔断过敏**:`allowed_fails: 1` + `cooldown_time: 60` → 引擎
  一次超时 = 模型门户级 60s 全断。**已改**(2026-11-13 用户批准):`allowed_fails: 3` +
  `cooldown_time: 30`(`~/docker/LLM-Portal/litellm/config.yaml` router_settings,litellm
  容器重启生效,端到端验证通过)。
- dsh 客户端请求体里的 `tensorfold:{enable_thinking:…}` vendor 块引擎不读(见 PROFILE.md
  首 token 诊断节),客户端要控制 thinking 用顶层 `chat_template_kwargs` / `thinking_budget`。

## 后续(2026-11-24)

本篇事故链第 1 条"ufw + fail2ban 启用"中,**Web 层防护实际未生效**:fail2ban 的 nginx 规则挂在
input 钩子,而 Docker 发布的 80/443 走转发路径;两条 ufw 防爆破 DENY 被 ALLOW 规则遮蔽。
已于 11-24 修复并实测,以
`2026-11-24-vps-fail2ban-web-ban-ineffective-ufw-order-fix.md` 为准。
