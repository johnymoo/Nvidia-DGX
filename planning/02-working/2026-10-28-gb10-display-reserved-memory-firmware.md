# GB10 "Display Reserved Memory" 固件调研(2026-10-28)

## 问题

社区帖子称 DGX Spark 10 月更新后可在 BIOS 中把 Display Reserved Memory 从默认
2GB 调到 0.5GB/Auto,`free -h` 总量 121Gi → 123Gi。需要确认:我们两台
xFusion FusionXpark GB10 是否需要/能否升级固件拿到该选项;能否不进 BIOS 设置。

## 主机现状(2026-10-28 实测,只读)

| 项目 | gb10 | gb10-2 |
|---|---|---|
| 机型 / 主板 | FusionXpark GB10 / BC67MBSA | 同 |
| BIOS | AMI `01.53.05.01`,build 2026-07-30 | 同 |
| fwupd SoC FW (GUID 11f5dd1a-…) | `0x05000003`(2026-09-21 从 0x00000001 刷入) | `0x05000003` |
| fwupd EC (ec628e4f-…) / USB-PD (00c187ee-…) | `0x0a000001` / `0x00000516` | 同 |
| DGX OS | 7.5.0(OTA 7.5.0 于 2026-08-10) | 7.5.0 |
| 内核 / 驱动 | 6.17.0-1014-nvidia / 580.142 | 同 |
| `MemTotal` | 127535976 kB(=121Gi,即默认 2GB 预留) | 同 |
| `fwupdmgr get-updates` | 三项均"latest available" | 同 |
| Secure Boot | disabled(Setup Mode) | 未查 |

apt 中已有 DGX OS 7.6.0(`dgx-release 7.6.0`、kernel `7.0.0-1019`、driver
`580.178.04`、`dgx-spark-ota-update-meta 26.09.x`)待升级——这是 OS 层的"10 月
更新",**不含** xFusion BIOS;未执行。

## LVFS 固件源(cdn.fwupd.org firmware.xml,2026-10-28 拉取)

`com.xfusion.fusionxpark.socfw.firmware` 仅两个版本:

- `0x4000001` = `SOCFW_BIOS_01530401.cab`(01.53.04.01,2026-06-25)
- `0x5000003` = `SOCFW_BIOS_01.53.05.01.cab`(01.53.05.01,2026-08-31,**当前最新**)

两版 cab 均留存于 `gb10:~/fw-xfusion-20260921/`。

## BIOS 胶囊解包结论

方法:cabextract → `socfw.cap`(FMP 胶囊,payload 为 NVIDIA `MSS1` 包)→ 在
0xdd81ca 处 LZMA-alone 解出 32MB UEFI 镜像 → `uefi-firmware-parser -e` →
DXE 驱动 `c79e959c-3287-4516-9e98-149374fed05c`(FormSet "Advanced Menu")→
解析 HII 字符串包 + IFR。

01.53.05.01 中 "Display Reserved Memory":

- 路径:Advanced → Advanced Menu → **Platform Configuration** → Display Reserved Memory
  (不在任何 SUPPRESS_IF 之内,可见)。
- 选项:**`2 GB`(值 3,默认)/ `4 GB`(值 5)**。无 0.5GB / 512 MB / Auto。
- 存储:EFI 变量 `NVIDIA_CONFIG_DATA`,GUID `284e19b9-235f-4aab-ae4c-190456d1bd76`,
  1 字节,offset 0,属性 `0x3`(NV|BS,**无 RT**),`RESET_REQUIRED`。
- 01.53.04.01 中**不存在**该选项(字符串计数 0)。

同 FormSet 内还有一批 `SUPPRESS_IF TRUE` 永久隐藏的调试项(Available System
Memory、iGPU Memory Carveout、DRAM Voltage 等,存 `AmmData` 变量),不要碰。

## 与 NVIDIA 官方时间线对照

NVIDIA DGX Spark release notes(docs.nvidia.com,2026-10-21 更新):

- 2026-07:"Adjustable Display Reserved Memory",BIOS 可在 2GB(默认)与 4GB 间切换。
  → xFusion 01.53.05.01 对应的就是这一版能力。
- 2026-10:"Dynamic Display Reserved Memory",新增 UEFI 选项按显示使用自动优化
  carveout;无显示器时可自动降到最小 512MB。配套 DGX OS 7.6.0;NVIDIA 原厂机
  固件 UEFI 1.111.17 / EC 3.13.7 / USB-PD 0.5.25 / SoC 2.158.15。
  → 帖子中 0.5GB/Auto 即此版本。xFusion 尚未在 LVFS 发布对应版本。

## 结论

1. **要拿到 0.5GB/Auto 必须升级 BIOS,但 xFusion 目前没有可升版本**(LVFS 最新
   即已装的 01.53.05.01)。需等 `com.xfusion.fusionxpark.socfw.firmware` 出现
   `> 0x05000003` 的版本。
2. **不进 BIOS 不能从 Linux 设置**:`NVIDIA_CONFIG_DATA` 无 RUNTIME_ACCESS,
   `/sys/firmware/efi/efivars` 中不可见(已验证)。唯一免进菜单的路径是预启动
   环境(UEFI Shell `setvar … -nv -bs`,可借 ESP + `startup.nsh` + `efibootmgr
   --bootnext` 无人值守),Secure Boot 关闭使其可行;但当前固件只认 3/5 两值,
   启动固件含 "Carveout Size:%d not correct" 校验,写未定义值无收益且有风险。
3. OS 侧 7.6.0 升级与本议题解耦,属独立维护决策(现网推理栈在跑,需窗口 +
   先验证 kernel 7.0 / driver 580.178 与 TensorFold/vLLM 栈兼容)。

## 追问:能否直接刷 NVIDIA 官方固件?(2026-10-28)

**不能。** LVFS 上确有 NVIDIA 官方 DGX Spark 固件(`com.nvidia.dgx.spark.{socfw,ec,usbpd2}.firmware`,
最新 2026-09-28:SoC FW `0x2009e0f`、EC `0x3000d07`),但:

- 每个组件声明 `hardware-requirement 659d0635-3f3d-5f88-9f42-87dce8c33283`(NVIDIA
  原厂机身份);xFusion 组件要求 `dc37a46d-2ba1-5a5b-85a0-b8a19337c9e3`。实测
  `fwupdtool hwids`:本机(Manufacturer=XFUSION, Family=DGX Spark)命中 `dc37a46d`,
  不含 `659d0635` → fwupd 设备匹配在源头即拒绝。
- 设备 GUID 亦不同:本机 SoC FW 设备 `11f5dd1a-…` vs NVIDIA 自有 GUID。
- 版本线完全分叉(NVIDIA `0x2009e0f` vs xFusion `0x5000003`;EC `0x3000d07` vs
  `0xa000001`),是各自基于 NVIDIA BSP 按板级(DTB/引脚/EC 型号)构建、各自签名的
  不同镜像,非同一镜像的不同版本号。
- 手动 capsule-on-disk 也会被拦:平台 FMP 按 ImageTypeId 过滤,且 NVIDIA 签名不
  在 xFusion 信任链内;绕过校验强刷≈变砖,GB10 无 BMC、无本地恢复。
- 各 OEM(ASUS/Dell Pro Max/Lenovo…)在 LVFS 上均为独立组件,同原则,属有意设计。

可走的"官方"路:xFusion 渠道(等其 LVFS 发布,或向 xFusion 支持/经销商催
NVIDIA 2026-10 BSP 的 rebase);OS 层官方更新(DGX OS 7.6.0、NVIDIA repo 内核/
驱动)与品牌无关、可用,但不含 BIOS 选项。

复查 2026-11-11:LVFS 上 xFusion(SoC FW `0x5000003`/EC `0xa000001`/USB-PD
`0x516`,均 2026-08-31)与 NVIDIA 官方(2026-09-28)均无新版本;两台
`fwupdmgr get-updates` 仍报 "No updates available";NVIDIA release notes 无
11 月条目(页面 2026-11-04 更新,内容仍以 10 月为最新,并注明版本表仅适用
Founders Edition、GB10 合作伙伴机器可能不同步);apt 候选亦无变化
(DGX OS 7.6.0 / ota-meta 26.09.2 / kernel 7.0.0-1019 仍待升)。

## 后续动作

- 定期检查新固件(任一主机):
  `fwupdmgr refresh --force && fwupdmgr get-updates`
  或在 Mac 上:
  `curl -sx http://192.168.88.2:7890 https://cdn.fwupd.org/downloads/firmware.xml.gz | gzcat | grep -o 'com.xfusion.fusionxpark.socfw[^<]*' ; … | grep -o 'version="0x[0-9a-f]*"'`
- 新固件到达后:先按上文方法解包,确认选项值;两台先后 `fwupdmgr update`,保留
  旧 cab 以便回滚;重启进 BIOS 选 Auto/0.5GB(或 setvar 写新值);核对
  `MemTotal` 增至 ~123Gi;重跑模型热身/精度门禁。
