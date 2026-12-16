# 2026-11-24 VPS 安全修复:fail2ban Web 封禁不生效、ufw 防爆破规则被遮蔽(已修复)

主机:`vps-tencent-tokyo`(43.167.173.46,腾讯云轻量,2 vCPU / 3.6 GiB)。本篇以实机核实为准,
**取代 `2026-11-13-vps-wg-hardening-outage.md` 事故链第 1 条中"ufw + fail2ban 启用"的 Web 层结论**。

## 背景

用户报 portal 上 `deepseek-v4.1-flash-1017` 访问不了。排查结论:gb10 侧(模型、WG、反向隧道)
全部正常,VPS 本机内存与 swap 耗尽(load 43),用户已重启。随后的安全检查发现下列问题
(内存根因由用户自行排查,不在本篇范围)。

## 发现(均对实机核实)

| # | 问题 | 证据 |
|---|---|---|
| 1 | fail2ban 三个 nginx 规则的封禁不拦截任何流量 | 默认动作 `nftables`,链挂在 `hook input`;nginx 的 80/443 是 Docker 发布端口,流量经 DNAT 走 FORWARD,不经过该钩子。实测:用户出口 IP 在 `nginx-bruteforce` 封禁名单内,真实 HTTPS 请求仍 0.14 s 返回 |
| 2 | 自定义过滤器过宽,误封正常用户 | 旧规则把所有 401/403/429、以及所有 `POST …login/auth/signin/api/token…`(含成功登录)计为失败。用户出口 IP 116.232.11.87 被封 2 次(11-22、11-24 22:09:46 封 24 h),112.82.244.2 被封 2 次;触发源是用户自己客户端的 `POST /v1/images/edits 403` ×55 |
| 3 | ufw 两条防爆破 DENY 从未生效 | `ALLOW 36392` 在第 2 行、DENY 在第 19/20 行,先匹配到的放行。195.178.110.23 持续爆破至 11-24 22:20(11-15 起 603 条 auth.log),约 10 天内被 fail2ban 重复封 201 次 |
| 4 | Web 登录口持续被爆破与扫描 | 9-1 至 11-24:`POST /api/v1/auth/login` 401 ×15,874、429 ×4,970、400 ×1,877,涉及数十个 IP;扫描 `/.env`、kube token、HF token、`.codex/auth.json`、`.vault-token`、`.ssh/authorized_keys`;sub2api 专项扫描器 `daye-sub2api-fofa10000`(10-27/28)与 `cve-2026-87902-poc` |

未发现:外部 IP 登录成功(日志期内 login 200 仅 1 次,为正常用户会话;其余 200 均为前端兜底页);
`.env` 实际泄露(逐站点实测,200 响应全部是 HTML);陌生账号、密钥、sudo 命令;从 /tmp、/dev/shm
运行的进程;多余 SUID;dsh hub 公开子域缺少鉴权(首页为静态引导页,其余路径一律 401)。

## 处置(2026-11-24 23:40–23:55 CST)

1. `/etc/fail2ban/filter.d/nginx-bruteforce.conf`:收窄为只认失败登录——
   `POST /api/v1/auth/login` 的 400/401/403/429,及其他 login 类 POST 的 401。
2. `/etc/fail2ban/jail.d/zz-docker-forward.local`:三个 nginx 规则改 `banaction = iptables-multiport`
   + `chain = DOCKER-USER`(FORWARD 路径的第一条链)。`sshd` 规则不变。
3. `/etc/systemd/system/fail2ban.service.d/after-docker.conf`:`After=docker.service`——
   原单元与 docker 无顺序关系,排前则 nginx 规则开机起不来。
4. `nginx-bruteforce` 的 `ignoreip`:`127.0.0.1/8 ::1 116.232.11.87 112.82.244.2 101.34.189.59 67.230.186.138`
   (用户出口 IP + 自有服务器;原仅对该规则生效,11-25 起 `sshd` 规则也豁免同样的 4 个地址,见下文追加处置)。
5. ufw:两条 DENY 重新插到第 1、2 位;删除 18789 的残留放行(openclaw 已下线,无服务监听)。

## 验证

- 拦截实测:临时封禁一个测试源,其访问 443 `rc=7`(连接被拒),解封后恢复;三个 nginx 规则逐一验证
  (零封禁的两个规则在首次封禁时规则才落地,已验证落地即生效)。
- 新过滤器离线回放最近 40 万行:匹配 1,144 条 / 35 个 IP,全部是攻击者的 login 401;用户与本地 IP 匹配 0。
- 白名单实测(运行中的规则 + 临时测试日志):4 个白名单 IP 各 8 次登录失败均未被封;非白名单测试 IP
  6 次即被封;测试后已解封、摘除日志、删除测试文件。
- ufw 改动前后:容器出网 200、litellm→gb10(WG)200、nginx 443 正常、18890 反向隧道监听在;
  改动后 195.178.110.23 的 DROP 计数开始增长。

## 复查(2026-11-25 00:33–07:33 CST,修复后 7 小时)

- Web 登录爆破:仅 1 波——07:18 `199.193.124.135` 试 5 次均 401,同一分钟被 `nginx-bruteforce` 封禁,
  之后 13 个包被 `DOCKER-USER` 拒绝;无登录成功。对照 11-23 07:00–19:00 每小时 9–36 次(阵发性,非持续)。
- 凭据文件扫描仍在继续(20 个 IP、`.env`/令牌类路径 4,300 余次):全部 404;34 个 200 实测为
  `coding.onlyservice.io` 前端首页兜底页(请求带 `Accept-Encoding: gzip` 时日志记 ~1.38 KB,解压即 3.4 KB 的首页,不含配置项)。
- SSH 爆破仍在继续(5 个 IP、80 条失败;此为开递增封禁之前的状态):每个 IP 1 小时封禁到期后几分钟内再次被封,每小时实际只能试 3 次;
  `195.178.110.23` 被 ufw DENY 直接丢弃 1,417 个包(不再进入 auth.log)。
- 统计口径注意:nginx 日志时间是 UTC,rsyslog 的 auth.log 是 ISO 时间戳(`2026-11-25T05:09:04+08:00`),
  两者都要换算后再按窗口过滤。

## 追加处置(2026-11-25 08:17 CST,用户要求):SSH 规则递增封禁

- `/etc/fail2ban/jail.d/zz-sshd-increment.local`:`[sshd]` 开 `bantime.increment`,
  `bantime.maxtime = 1w` 封顶。重复封禁按时长翻倍:1h → 2h → 4h → 8h → 16h → 32h → 64h → 1w。
  `[sshd]` 的 `ignoreip` 豁免与 Web 规则相同的 4 个自有地址——递增会放大误封后果,
  而本机 SSH 仅公钥,封禁只是降噪,豁免自有地址可避免自动化误封管理入口。
- `/etc/fail2ban/fail2ban.d/zz-dbpurgeage.local`:服务级 `dbpurgeage = 1w`(默认 1 天),
  避免隔天重启忘掉短封禁攒下的计数。**该参数属于服务级配置,写在 `jail.d` 里会被静默忽略**
  (首次就放错了位置,运行时读回仍是 86400 才发现)。生效中的封禁不会被清。
- 生效机制(读 1.0.2 源码 `server/observer.py`):每次封禁时从数据库读该 IP 的上一次封禁记录,
  计数 +1 后按计数算时长;**手动 `unbanip` 会删除该记录、计数归零**,验证必须走自然到期。
- 验证:
  - 隔离实例(独立配置目录/数据库、空动作、20 秒封禁)走完整的"到期 → 再犯 → 再封":
    第 1/2/3 次封禁的 `(bancount, bantime)` 为 `(1, 20s)`、`(2, 40s)`、`(3, 80s)`。
  - 生产:`213.209.159.209` 于 08:16:57 再次被封,数据库记录为 `bancount=2, bantime=7200`
    (此前恒为 1 小时);运行时 `increment=True`、`maxtime=604800`、`dbpurgeage=604800`。
- 开启前被封的记录计数都是 1(当时未开递增),所以现有攻击 IP 从现在起逐级上涨;
  持续不改的话累计约 5 天后到 1 周封顶。
- 回滚:删除上述两个文件后 `systemctl restart fail2ban`。

## 运维注意

- **改 fail2ban 配置后用 `systemctl restart fail2ban`,不要 `fail2ban-client reload`**:1.0.2 下
  reload 一个 banaction 变了的规则,会摘掉旧动作却不挂新动作,规则变成"无动作"。
- 回滚:删除 `zz-docker-forward.local` 与 `after-docker.conf`,用 `/root/security-fix-20261124/`
  的备份(原过滤器、`jail.local.bak`、`ufw-numbered.before`、`iptables-S.before`)还原,重启 fail2ban。
- `fail2ban-regex <日志> <规则名>` 不套用该规则的 `ignoreip`(实测 0 行忽略),不能用来验证白名单。
- 公网可达端口(外部实测):80/443/36392、21001–21005(ssh 中继)、21115–21117(RustDesk)。
  `DOCKER-USER` 为空时 ufw 不约束 Docker 发布端口;8080(sub2api)、8428 等目前只靠腾讯云防火墙拦截。

## 剩余建议(未改动,待用户决定)

- RustDesk `hbbs`/`hbbr` 未带 `-k`:公开的注册/中继服务器,第三方可借用带宽与内存。
- `8888/tcp` 放行规则没有对应服务。
- chriswang 名下 13 把密钥均等同 root(NOPASSWD sudo),含 CI/部署密钥与 dsh-remote 机器;
  自动化用途的密钥可加 `from=` / `command=` 限制。
- `ubuntu`、`lighthouse` 为云初始化账号:密码可用 + NOPASSWD sudo(SSH 白名单已排除,风险低)。
- nginx `access.log` 488 MB、`error.log` 188 MB;后者主要是大请求体落临时文件的 warn。
