# gb10 服务裁剪(2026-09-19)

> **2026-09-20 附录（第二轮，已执行并验证）**：授权"先停掉 sing-box/xray, dcgm-exporter"。
> - sing-box/xray：09-19 停用后曾被重新拉起（disabled 但 active，进程 Sep19 启动）；
>   本次 `systemctl stop` 后 `pgrep` 为空，UnitFileState 仍 disabled，重启不自启。
> - `private-llm-dcgm-exporter`（两节点，restart=unless-stopped）：`docker stop`，
>   已停状态跨 docker/主机重启保持。恢复：`docker start private-llm-dcgm-exporter`。
>   影响：private-llm 监控栈失去 DCGM GPU 指标（vmagent 仍上报主机指标）。
> - 效果：gb10 available 3.7→4.4 GiB；gb10-2 7.6→8.0 GiB。
> - 复查发现 sing-box(123M)/xray(155M) 本次 RSS 远小于 09-19 记录的 1.18G/722M。
> - 盘点结论：两机其余非引擎占用合计 <0.5 GiB，无隐藏大头；宿主内存主体是 GLM
>   引擎自身（99.8 GiB UMA pinned + ~10 GiB 进程 RSS）。候选（均未动，待用户挑选）：
>   cups+cups-browsed ~35M、1panel-agent+core ~185M、ollama 47M（无模型加载、无 GPU
>   占用）、head 的 gdm+Xorg+pipewire ~80M（代价：本地图形控制台）、worker 的
>   ModemManager/gnome-remote-desktop（小头）。保留项：qwen36-8004-proxy（AGENTS.md
>   保护）、vmagent、local-portal（dev 端口注册）、cc-connect、hermes-telegram-guard、
>   worker wireguard（private-llm 网络路径，496KiB）。pdf2md/tradingagents/rife-interp
>   在本轮之前就已是停止状态。

> **2026-09-21 附录(第三轮,已执行并验证)**:用户指令"gb10 上 singbox、1panel
> 这些服务都停掉、去掉开机重启"。
> - 复查发现 sing-box(09-20 22:59 CST 启动)/xray(09-20 19:45 CST 启动)在 09-20
>   第二轮停止后又被手动拉起(UnitFileState 一直 disabled 但 active,第三次复现)。
>   本轮 `sudo systemctl stop sing-box xray` + 重新断言 `disable`:10808/10809/10810
>   全部关闭,pgrep 为空。
> - 1panel-core / 1panel-agent:本就 inactive + disabled,无需处置,已验证。
> - 排查 cron(用户+root)/cron.d/cron.daily/rc.local:无任何自动拉起来源 →
>   历次重启均为人工 `systemctl start`。停止时 10808 上仅 sing-box↔xray 自身
>   互访,无外部使用者,无下载中断。
> - 结论:四单元 stop+disable 齐备,重启不自启;若第四次被拉起,先问谁在手动 start。

> **2026-09-21 附录(第五轮,已执行并验证)**:用户指令"local-portal / modelctl
> webui / cc-connect / cluster_status 停掉、去掉开机启动;查 codex 谁起的;评测
> 默认 agent 改用 pi agent(已写入 AGENTS.md policy 2026-09-21)"。
> - 四个 user 单元(Linger=yes,default.target.wants 自启)`systemctl --user stop`
>   + `disable`,验证 disabled + inactive、进程清空,下次重启不自启。恢复:
>   `ssh gb10 'XDG_RUNTIME_DIR=/run/user/1000 systemctl --user enable --now local-portal modelctl-webui cc-connect cluster-display-status'`。
> - codex 溯源:app-server 守护(node 8403 → codex 8416,~126M)为 09-03 23:22
>   起的孤儿(PPID=1,监听 ~/.codex/app-server-control/),无 system/user 自启
>   单元、无 X autostart → 重启即清零。09-21 07:47 的 NVFP4 评测链由
>   `setsid nohup bash -c "cd ~/glm53-nvfp4-eval/... && HF_HOME=/tmp/hf-nvfp4
>   ./run-recipe.sh recipes/glm-5.3-flash.yaml"` + `codex app-server proxy` 拉起
>   (PPID=1,在跑,未干预;tmux 只有 nvtop/top,非 tmux 手动)。pi agent 未装在
>   gb10(npm-global 仅 agently-cli),后续评测从 Mac 侧用 pi agent 起。
> - 明确保留未动:private-ds-vps-tunnel(private DS 网络路径)、pipewire/gpg/
>   gcr-ssh-agent 等桌面辅助单元。

> **2026-09-21 附录(第六轮,只读复查 worker)**:gb10-2 内存盘点。
> - used 4.0Gi / available 115Gi,无引擎进程;容器仅 vmagent 27M +
>   wireguard 496Ki(保护项);dcgm-exporter 维持停止 ✓。
> - **旧疑点关闭**:gdm3 已 inactive 且 default target=multi-user ✓("受阻待用户
>   执行"项已完成);polkitd 1.46G 疑泄漏已消失(现 6M,进程 1d15h 前重启过)。
> - admin Linger=no → 现存的 pipewire/wireplumber/xdg-portal 用户栈重启后不会
>   再起,无需处理。
> - 剩余可选项(合计 ~150-250M,均需交互 sudo,未动):bluetoothd 62M(最大单项)、
>   cups+cups-browsed ~15M、ModemManager/gnome-remote-desktop/colord/avahi 等
>   桌面与硬件插件各 5-15M、snapd 24M。

> **2026-09-21 附录(第七轮,打印+蓝牙)**:用户指令"打印和蓝牙关掉,开机不启动"。
> - **gb10(head)**:cups.service/socket/path/cups-browsed 本就 disabled+inactive,
>   无需动;bluetooth.service 原 enabled+active,已 `sudo systemctl disable --now
>   bluetooth.service`(移除 bluetooth.target.wants 与 dbus-org.bluez 别名),
>   验证 disabled+inactive,重启不自启。恢复:`sudo systemctl enable --now
>   bluetooth`。
> - **gb10-2(worker)**:五个单元(cups.service/socket/path、cups-browsed、
>   bluetooth)均 enabled+active,但 admin sudo 需要密码(NOPASSWD 仅限 maintenance
>   包装器,不含 systemctl)→ 用户已交互执行
>   `ssh -t gb10-2 'sudo systemctl disable --now cups.service cups.socket cups.path cups-browsed.service bluetooth.service'`,
>   复核:五单元 disabled+inactive、cupsd/cups-browsed/bluetoothd 进程为空,
>   重启不自启。恢复:`sudo systemctl enable --now cups cups.socket cups.path cups-browsed bluetooth`。

> **2026-09-21 附录(第八轮,head 内存极限应急)**:背景:NVFP4 评测在跑
> (vllm worker 87GiB + API 2.4G + Engine 1G ≈ 90GiB),available 仅 445MiB,
> shared 3.2GiB(shm 类不可回收),无 swap。用户指令"看看还有什么可以关掉省内存"。
> - 已 stop+disable(重启不自启,均不影响在跑评测;8890 HTTP 200 验证):xray+
>   sing-box(第 N 次被拉起后再停,~95M)、ModemManager、avahi-daemon(+socket)、
>   colord、rtkit-daemon、switcheroo-control、accounts-daemon、
>   gnome-remote-desktop、wpa_supplicant、fwupd、snapd(+socket)。合计 ~180-200M,
>   available 445→498MiB。恢复:`sudo systemctl enable --now <各单元>`。
> - 保留未动:vmagent 43M(评测期间监控)、codex 栈 55M(909517 proxy 正驱动当前
>   评测;结束后可 kill 8403 8416 收遗留守护)、dgx-dashboard×2、nvtop(控制台)、
>   qwen36-8004-proxy(AGENTS 保护)、multipathd/lldpd/rasdaemon/smartmontools
>   (运维价值)。journald 磁盘 4.0G(非内存)可 vacuum。
> - 结论:host 侧可抠的已见底(剩余全部 <100M/项);GiB 级余量应从下次 launch
>   参数拿:当前 `--gpu-memory-utilization 0.88 --max-model-len 350000`
>   (tag launched-6g-350k),降 util 至 ~0.84-0.85 或缩 max-model-len 可给主机
>   留 4-6GiB。

状态:**已执行并验证**(gb10 侧)。授权:用户当次指令"head: 停掉 sing-box/xray,
hermes family-agent, tradingagents; worker: 关闭桌面。以上系统重启后保持关闭"。

## 证据快照(执行前)

- gb10 `free -h`:119Gi 总,used 8.8Gi,available 110Gi,无 swap;无 GPU 计算进程。
- 大头:sing-box 1.18G、xray(系统 balancer)722M、专用 xray(10810)≈ 数百 M、
  dcgm-exporter 530M(保留)、hermes family-agent 网关 329M、tradingagents 容器 196M。
- gb10-2:available 113Gi;polkitd RSS 1.46G 疑泄漏(未动);GNOME 桌面(gdm/
  gnome-shell/Xorg)约 400M。

## 变更清单(gb10,均验证通过)

| 对象 | 处置 | 重启后 |
|---|---|---|
| `sing-box.service`(TUN 透明代理) | stop + disable | 不自启 |
| `xray.service`(10808/10809 balancer) | stop + disable | 不自启 |
| 专用下载 xray(10810,c36s801,用户孤儿进程 PID 2212800) | kill | 不自启(无单元) |
| `hermes-gateway-family-agent.service`(user 单元) | stop + disable | 不自启(linger=yes 故必须 disable) |
| `tradingagents-ashare` 容器 | docker stop | 不自启(策略 unless-stopped,stop 语义保证) |

验证:10808/10809/10810 全部关闭;`pgrep sing-box|xray` 与 hermes 网关进程为空;
`docker ps` 无 tradingagents;family-agent active=inactive enabled=disabled。

明确保留(不在指令范围):dcgm-exporter、vmagent、qwen36-8004-proxy、ollama、
`hermes-telegram-guard.timer`(系统级 enabled,内存占用可忽略)、pdf2md/lexdata。

## gb10-2 关桌面:受阻,待用户执行

admin 仅有密码 sudo;NOPASSWD 只覆盖 `gb10-ds4-worker-maintenance` 包装器
(check/apply-basic/restart-docker/configure-fabric/remove-swap/apt-use-tuna,
不含 gdm);root SSH 从 Mac 与 gb10 均拒(publickey/password)。
请交互执行:

```bash
ssh -t gb10-2 'sudo systemctl stop gdm3 && sudo systemctl disable gdm3.service'
# 若 disable 报 static 无可禁用,改用(或追加)默认目标降级,单独即可保证桌面不自启:
ssh -t gb10-2 'sudo systemctl set-default multi-user.target'
```

注:stop gdm 会立即结束该机本地图形会话;SSH 会话与 pts/1 上的 nvtop 不受影响。

## 策略更新(同日 2026-09-19):下载代理改指 192.168.88.2

上文"模型下载代理暂不可用"的后果已被新策略取代:用户指令下载改走
`192.168.88.2` 的 LAN 代理(已写入 AGENTS.md policy 2026-09-19)。

- HTTP 主用 `http://192.168.88.2:7890`;SOCKS5 备选 `192.168.88.2:7891`。
- 双机验证:generate_204 ≈0.1s;HF API 200(gb10-2)/可达(gb10)。
- 吞吐实测(20–40MB range,双轮):单连接 0.2–2.6 MB/s 波动,且 HTTP 与
  SOCKS5 路径快慢两轮互换(波动来自上游节点,与入站协议无关)→ 大权重
  下载用 aria2c / hf_transfer / 并行 range,卡住先重试再怀疑代理。
- 用法:`export http_proxy=http://192.168.88.2:7890 https_proxy=http://192.168.88.2:7890`。

## 后果与恢复命令

后果:gb10 出站改为直连;本机使用 127.0.0.1:10808/10809 的程序会失败;
~~模型下载代理策略(AGENTS.md,c36s801 :10810)暂不可用,下载前先恢复~~
(已 superseded:同日改走 192.168.88.2 代理,见上节,无需恢复旧栈)。
当时观察(非本次变更):16:08 起 gb10 出现 `glm53-exl3-head` 容器、16:10 起
gb10-2 root 跑 `/opt/glm53/patch_cache_reset.py`,为并行进行的 GLM EXL3 拉起,未干预。

恢复(需要时逐项执行):

```bash
# 系统代理栈
ssh gb10 'sudo systemctl enable --now sing-box xray'
# 专用下载代理:先刷新配置(仅节点变化时重建),再确认 10810 已监听
ssh gb10 'sudo python3 ~/dsv41-eval/bin/update-model-proxy.py'
ssh gb10 'ss -ltn | grep 10810' || ssh gb10 'nohup /usr/local/bin/xray run -c ~/dsv41-eval/xray-c36s801.json >> ~/dsv41-eval/xray-c36s801.log 2>&1 & sleep 1; ss -ltn | grep 10810'
# hermes family-agent 网关
ssh gb10 'systemctl --user enable --now hermes-gateway-family-agent.service'
# tradingagents(恢复后 unless-stopped 策略依旧,重启自启)
ssh gb10 'docker start tradingagents-ashare'
```

内存收益:gb10 available 110Gi → 112Gi(且期间 GLM head 容器已开始加载);
另回收 sing-box+双 xray+网关+容器约 2.5–3G 常驻。gb10-2 桌面关闭后预计再回收约 400M。
