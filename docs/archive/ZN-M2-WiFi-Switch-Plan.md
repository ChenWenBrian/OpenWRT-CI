# ZN-M2 WIFI-YES / WIFI-NO 切换方案（已归档）

> **归档状态**：已归档（暂不实施）  
> **归档日期**：2026-12-08  
> **当前替代方案**：[`Scripts/wifi-driver.sh`](../../Scripts/wifi-driver.sh)（仅内置于 `ZN-M2-WIFI-YES` 固件的 `/usr/bin/wifi-driver`）+ 独立的 `ZN-M2-WIFI-NO` 固件。

## 归档说明与暂缓原因

本方案（通过同批次配对双固件 + `sysupgrade` 整机切换，或进一步演进为双槽常驻方案）整体工程复杂度、实机验证成本与后续维护难度均较高，综合评估后**暂不实施，先归档保留**：

1. **CI 构建链路改造成本与上游同步难度高**：
   - 需要改造或分叉公共工作流 [`WRT-CORE.yml`](../../.github/workflows/WRT-CORE.yml)，在构建前统一解析并锁定 ImmortalWrt 源码 SHA、所有 feeds 与外部包版本，保证 YES / NO 两份产物严格来自同一代码基线。
   - 需要为 YES / NO 维护隔离的构建目录与 `.config`，在镜像内注入只读构建标记 `build.json`，提取 FIT 镜像内的 DTB 并反编译核对 Q6 / ETR / M3 dump / ramoops 四处保留内存，再汇总生成 `pair.json`、`sha256sums.txt` 和统一配对产物。这部分定制逻辑较重，后续跟随上游仓库同步维护成本大。
2. **整机刷写切换的实机风险与验收门槛高**：
   - 单槽切换每次都要执行 `sysupgrade` 擦写 NAND 并重启，存在断电/刷写中断导致无法启动的固有风险，必须依赖备用机先完成 YES ↔ NO 往返测试、错误拦截验证、温升与功耗标定，并准备好 U-Boot / TTL 救砖通道。
   - 跨模式配置保留边界复杂：需反复核对 `/etc/config/wireless`、第三方应用状态路径（Tailscale、frpc、Dante 等）以及避免旧 `/etc/modules.conf` 黑名单或完整 overlay 污染新固件。
   - 若后续演进到第 7 节的双槽常驻方案，还会涉及板级公共 DTSI 中的固定 `ubiblock` 启动参数、U-Boot `bootcmd`、UBI 卷布局及 NAND 容量评估，改造成本与变砖风险更高。
3. **现阶段先跑轻量的 `wifi-driver.sh` 方案**：
   - 目前先采用轻量的 [`Scripts/wifi-driver.sh`](../../Scripts/wifi-driver.sh) 方案运行一段时间：仅在 `ZN-M2-WIFI-YES` 固件中内置 `/usr/bin/wifi-driver`，通过 `/etc/modules.conf` 黑名单 `ath11k` 驱动实现免刷机开关无线（需重启生效）；若明确长期不需要无线，也可直接刷入同工作流产出的 `ZN-M2-WIFI-NO` 固件。
4. **重启本方案的触发条件**：
   - 经过一段时间实际运行后，如果仅靠 `wifi-driver.sh` 屏蔽驱动（不切换 DTB、不释放 Q6 保留内存，约 55–57°C）仍无法满足温控、功耗或内存需求，且确实存在高频或远程在完整 YES / NO 固件间安全切换的刚需，再重新启用本文档方案并按以下设计落地。

---

*以下为原始规划文档正文（归档保留）：*

# ZN-M2 WIFI-YES / WIFI-NO 切换方案

## 1. 目标与交付方式

在用户现有的 `OpenWRT-CI` fork 上，为 `qualcommax/ipq60xx` 的 `zn_m2` 构建同一批次的两个完整固件。一次命令切换后，设备重启进入目标固件。YES 应恢复板载无线，NO 应使用上游的无线包裁剪和 NO 设备树，行为与同一源码版本的上游构建一致。

第一版使用 **两份标准 sysupgrade 镜像 + 一个切换脚本**。每次切换由 ZN-M2 原生 NAND/UBI 升级流程写入目标镜像，内核、DTB 和 rootfs 一起切换。设备以当前已经刷入的版本启动，无需修改 U-Boot、分区表或 UBI 卷布局。切换会重新刷写 NAND 并重启，适用于偶尔改变节点用途。若需求变成两个版本常驻、本地随时切换且无需刷写，再按第 7 节单独做。上游 ZN-M2 的镜像使用 FIT，升级路径对 `zn,m2` 调用 `nand_do_upgrade`。 [镜像定义](https://github.com/VIKINGYFY/immortalwrt/blob/owrt/target/linux/qualcommax/image/ipq60xx.mk) · [平台升级代码](https://github.com/VIKINGYFY/immortalwrt/blob/owrt/target/linux/qualcommax/ipq60xx/base-files/lib/upgrade/platform.sh)

现有测量作为对照。历史 NO 设备约 43–52°C，YES 设备普遍超过 65°C，之前在 YES 上屏蔽驱动的设备约 55–57°C。设备、版本和放置条件有差异，因此用同一台 ZN-M2 的稳定温度和功耗验收。

## 2. GitHub Actions 构建

1. 在用户 fork 的测试分支新增一个仅手动触发的 ZN-M2 构建任务，沿用 fork 现有的用户定制，不改现有定时构建。检查 fork 的 `QCA-ALL.yml`、`WRT-CORE.yml` 和 `Scripts/Settings.sh`。当前公开工作流以 `owrt` 为源码分支，并靠配置名末尾的 `WIFI-YES` / `WIFI-NO` 推导 `WRT_WIFI`。建议保持这两个配置入口，使用独立的仅 ZN-M2 设备筛选。 [QCA 工作流](https://github.com/VIKINGYFY/OpenWRT-CI/blob/main/.github/workflows/QCA-ALL.yml) · [公共构建流程](https://github.com/VIKINGYFY/OpenWRT-CI/blob/main/.github/workflows/WRT-CORE.yml)
2. 如果能从历史 NO 发布记录找到源码 SHA、CI commit、构建配置和 feeds 版本，优先从该批次复现一对。否则在本次工作流开头统一解析并锁定 ImmortalWrt SHA、CI commit 和会影响产物的 feeds 与外部包源码版本，再让两个子任务使用同一组锁定值。为两边保留独立工作树和有效 `.config`，避免 DTS 替换或编译目录相互污染。保存两边真正使用的 SHA，不能只记录分支名。
3. 分别从 `Config/IPQ60XX-WIFI-YES.txt` 和 `Config/IPQ60XX-WIFI-NO.txt` 继承，目标保持 `zn_m2`。共用网络默认配置、插件、CPU 调频、NSS 有线路径及用户定制。保留上游两模式各自的无线配置和依赖差异。确认 `Config/PRIVATE.txt`、手动覆盖和 `make defconfig` 没把 NO 的驱动和固件重新拉进来。 [YES 配置](https://github.com/VIKINGYFY/OpenWRT-CI/blob/main/Config/IPQ60XX-WIFI-YES.txt) · [NO 配置](https://github.com/VIKINGYFY/OpenWRT-CI/blob/main/Config/IPQ60XX-WIFI-NO.txt)
4. YES 保留原始 `ipq6018.dtsi` 引用。NO 走该批次上游 `Settings.sh` 的 `ipq6018-nowifi.dtsi` 替换。以当前源码为例，ZN-M2 的链路是 `ipq6000-m2.dts → ipq6000-cmiot.dtsi → ipq6018*.dtsi`。从本次镜像提取 FIT 内实际使用的 DTB，反编译后核对 Q6、ETR、M3 dump、ramoops 四处保留内存的 `reg`。当前上游的 NO 覆盖文件只调整保留内存，所以不能单凭 `wifi` 节点的 `status` 判断是否构建成功。保留上游同批次的节点状态、板型标识和校准定义。 [设置脚本](https://github.com/VIKINGYFY/OpenWRT-CI/blob/main/Scripts/Settings.sh) · [板级 DTS](https://github.com/VIKINGYFY/immortalwrt/blob/owrt/target/linux/qualcommax/dts/ipq6000-m2.dts) · [NO 保留内存定义](https://github.com/VIKINGYFY/immortalwrt/blob/owrt/target/linux/qualcommax/files/arch/arm64/boot/dts/qcom/ipq6018-nowifi.dtsi)
5. 加入 `/usr/sbin/wifi-mode` 和只读构建标记，例如 `/usr/share/zn-m2-wifi-mode/build.json`。标记写入镜像本身，包含板型、目标、模式、配对批次 ID 和源码 SHA。已启动模式从 `/rom` 的原始标记读取。保留现有的原生镜像兼容性元数据。
6. 将两个 `*-sysupgrade.bin`、`pair.json`、`sha256sums.txt`、两份最终配置及包清单、源码和 feeds 锁定记录、两份 DTB 的保留内存对照放到同一个 Actions artifact。建议命名为 `zn-m2-WIFI-YES-sysupgrade.bin` 和 `zn-m2-WIFI-NO-sysupgrade.bin`。两边都通过检查才生成配对产物。若保留 `factory.ubi` 供恢复，另列用途。检查映像尺寸和 ZN-M2 当前 UBI 布局的升级空间。

### 构建验收

| 检查 | WIFI-YES | WIFI-NO |
|---|---|---|
| 设备目标 | `qualcommax/ipq60xx`，板型 `zn,m2` | 同左 |
| 实际 FIT 中的 DTB | 上游 YES 的保留内存布局 | 上游 NO 的保留内存布局 |
| 无线包与文件 | 板载 `ath11k_ahb`、`ath11k`、IPQ6018 无线固件及 ZN-M2 校准数据可用 | 核对上游禁用项及 rootfs 中相关模块和无线运行固件确实缺席 |
| 其他变化 | 保持原有有线配置与用户定制 | 同左，列出由无线依赖带来的附带包差异 |
| 配对标记 | 同一批次 ID、模式 YES | 同一批次 ID、模式 NO |

确认最终镜像的包清单和 rootfs 文件；配置里写了 `=n` 只代表构建意图。对于无线固件、板型数据库和校准数据分别核对具体包，避免把 NO 中可能仍存在的板级数据误报成驱动存在。

## 3. 路由器切换入口

BusyBox `ash` CLI 即可。由电脑提前下载同一批次的产物，通过有线连接把目标镜像和清单传到 `/tmp`。切换脚本使用显式本地文件路径，方便在有互联网或离线的节点上使用。清单和镜像都从同一个可信 Actions 构建取得。SHA-256 校验用于确认镜像与该清单一致。

```sh
wifi-mode status
wifi-mode check no /tmp/zn-m2-WIFI-NO-sysupgrade.bin /tmp/pair.json
wifi-mode switch no /tmp/zn-m2-WIFI-NO-sysupgrade.bin /tmp/pair.json

# 切回时上传 YES 镜像及同一批次清单
wifi-mode switch yes /tmp/zn-m2-WIFI-YES-sysupgrade.bin /tmp/pair.json
```

- `status` 显示当前模式、批次、源码 SHA。只读标记缺失时显示“未纳入配对构建”，不猜测模式。普通上游固件首次迁入使用 LuCI 或标准 sysupgrade。
- `check` 和 `switch` 共用检查逻辑。核对板型、当前与目标配对批次、目标模式、镜像大小及 SHA-256，并执行 `sysupgrade -T "$image"`。清单记录配对批次及两个镜像的模式、板型、大小和摘要。用 JSON 解析器读取，避免把清单当 Shell 执行。
- `switch` 在校验前先取得互斥锁，避免两个切换并发。已在目标模式则直接退出。检查通过后调用原生 `sysupgrade "$image"`，保留标准配置。失败则报告原因并停止，跳过强刷、直接写 MTD/UBI 和额外的 `reboot`。写入和重启交由 sysupgrade 处理。上电后读镜像标记确认成功。 [sysupgrade 源码](https://github.com/VIKINGYFY/immortalwrt/blob/owrt/package/base-files/files/sbin/sysupgrade)
- 允许用不同批次做正常固件升级。升级到新批次后，再用新批次内配对镜像做模式切换。

## 4. 配置保留与首次迁入

- 首次建议在一台备用 ZN-M2 上进行。先用 `sysupgrade -b /tmp/zn-m2-backup.tar.gz` 备份，下载到电脑，备好两份已知可用的镜像，并核对实际设备的有线登录和恢复途径。
- 迁入首个配对 YES 时，先核对旧的 `/etc/modules.conf` 是否还有手工屏蔽的模块条目。把这些临时黑名单和针对 ath11k 自动加载的手工改动剔除，保留用户的其他条目。也可用干净安装后手工导入已核对的配置。避免整份旧 overlay 覆盖到新固件。
- 标准切换保留 OpenWrt 正常备份的配置范围，用 `sysupgrade -l` 预查。重点确认 `/etc/config/network`、`firewall`、`dhcp`、`wireless`、SSH 访问和节点所需的自定义配置。确保 YES 写好的 `/etc/config/wireless` 能经 NO 保存并带回 YES，NO 可保留配置文本且没有无线 PHY。实际跑一遍来回切换并检查。构建标记、驱动、模块自动加载文件始终取目标镜像自己的版本，不能进配置迁移名单。
- 用户手工装的应用、可执行文件和应用状态未必在默认备份范围。每次切换都要用的程序编进两边。Tailscale、frpc、Dante 等如在该节点启用，检查各自配置与状态路径并把必要文件纳入备份。标定待机温度时，两边运行同样的服务。 [OpenWrt sysupgrade 文档](https://openwrt.org/docs/techref/sysupgrade)

## 5. 实机验证

1. 首次从 YES 用有线连入。确认身份标记、LAN/WAN、SSH/LuCI、无线 PHY 和双频 Wi-Fi，验证一个客户端能关联和通信。记录便于恢复的管理地址。
2. 校验错误场景。错板型、错模式、错批次、镜像损坏或原生兼容性检查失败时都应停在刷写前。用一台备用机完成 **YES → NO → YES → NO**。每次观察正常启动，检查有线管理和原有节点服务。从 NO 回到 YES 时验证原先的无线设置仍能工作。
3. 每次确认无线硬件状态。使用 `iw phy`、`lsmod`、`dmesg` 和 `/sys/class/remoteproc/` 的 `name` / `state`。NO 应没有 ZN-M2 无线 PHY、没有这些 ath11k 驱动加载、没有无线 WCSS/Q6 固件进入运行态。区分 WLAN remoteproc 和系统里的其他 remoteproc。若运行内核导出 `/sys/firmware/fdt`，可复制到电脑反编译，对照实际内存布局。
4. 在同一台机器和同一摆放位置上测试，固定网口、链路速率、环境温度、服务和流量。至少记录三组 **YES 正常开启**、**YES 通过 LuCI 关闭无线**、**NO 完整固件**。如需与现有方案比较，再加 **YES 屏蔽 ath11k 后启动**。用相同名字的热区，每 30 秒采样，建议持续至温度稳定后再取最后 10～15 分钟的中位数与范围，并记录插座功耗和环境温度。优先在同一台机上也跑一次已知较冷的历史 NO 固件。最后报告绝对温度、温升（设备温度减环境温度）和功耗，历史 43–52°C 作为实测参照。
5. 如果新的 NO 在实机上仍明显高于历史 NO，先查源码 SHA、有效包清单和 DTB、CPU 调频、链路速率及后台服务。直到能解释差异前，保留两批次测量结果。若需要区分 DTB 与驱动的贡献，可以追加同源码、同 NO rootfs，只改变 DTB 的对照构建。

## 6. 失败与回退

镜像校验失败时应保留当前系统。目标系统正常启动但行为不符时，可用同一批次的反向镜像，通过相同入口回切。若启动后无法从有线访问，使用该机已验证的 U-Boot 恢复入口及适用镜像，并按需恢复电脑上的备份。第一版使用现有的单套启动布局，刷写中断时没有第二套自动接管。试跑工作流只负责产出镜像，实际刷机在备用机上手动触发。

## 7. 两套版本常驻、重启即选的实现条件

若后续需要切换时无需重新刷写，保留本方案产出的两套 **kernel FIT + rootfs**，再设计双槽。单 rootfs 加两个 DTB 可以切设备树，但无法同时提供上游 YES 与 NO 的完整包集合。双槽开发前先收集该台设备实际的 `/proc/mtd`、`ubinfo -a`、镜像尺寸、实际 U-Boot `bootcmd`、可用 UBI/环境命令以及救援方式。注意当前板级 DTS 的公共 include 中带有指向固定 `ubiblock` 的启动参数，必须验证槽位对应的 rootfs 选择。 [板级公共 DTSI](https://github.com/VIKINGYFY/immortalwrt/blob/owrt/target/linux/qualcommax/dts/ipq6000-cmiot.dtsi) · [U-Boot FIT 启动选择](https://docs.u-boot.org/en/latest/usage/cmd/bootm.html)

双槽要同时解决 FIT、rootfs、配置保存和升级行为。U-Boot 选槽后，内核必须挂载同槽的 rootfs。每槽最好有独立可写层，模式间共享的配置应显式迁移，避免叠加整个 overlay。升级工具要能明确定位并更新非活动槽，验证成功后才将其设为候选槽。有可用的启动计数与回退机制时，再验证候选槽失败回退。先在串口或已验证的本地恢复路径下做启动实验。能否在现有 NAND 装下两个完整的定制镜像，要用实测容量和这次的产物尺寸决定。

## 给执行 Codex 的交付要求

在我现有 fork 的测试分支上完成第 2～4 节，加入手动 Actions 构建入口。交付两份配对 sysupgrade 镜像、切换 CLI、构建报告和简要用法。用源码和实际产物核对上游 YES/NO 差异。保留当前用户定制。提交前检查 Shell 与 workflow 语法，运行构建并检查产物。报告实际完成的 CI 检查，实机刷写、温度和恢复结果由备用 ZN-M2 的测试记录确认。
