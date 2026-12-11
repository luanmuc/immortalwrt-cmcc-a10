# CMCC-A10 ImmortalWrt 构建仓库

给 CMCC-A10（MT7981B + SPI-NAND）用的 ImmortalWrt 25.12 构建仓库，只维护 **OpenWrt U-Boot 布局**（`cmcc_a10-ubootmod`）。

- 不建源码仓库：编译时浅克隆官方 `immortalwrt/immortalwrt`。
- 不锁官方源码：stable 追 `openwrt-25.12` 最新，dev 追 `master` 最新；每次构建的实际 commit 写进 `build-info.txt`。
- 每次发布型编译发独立 Release；旧 Release 就是回退包。
- 默认主题：Vantage，来自我们自己的 fork `luanmuc/luci-theme-vantage`，feed 固定在 `v1.2.2`。

## 发布通道

| 通道 | 源码分支 | Release |
|---|---|---|
| stable | `openwrt-25.12` | 正式 Release，设 Latest |
| dev | `master` | 标 Pre-release |

Tag 规则：

- stable：`v25.12-a10.YYYYMMDD-N`
- dev：`v25.12-dev.YYYYMMDD-N`

## 定时构建

GitHub Actions 每天 UTC 18:00（北京时间次日 02:00）检查一次；以 `2026-12-04` 为锚点，每 5 天真正编译一次 `stable`，并按 `release=yes` 自动发 Release。手动 `Run workflow` 不受 5 天限制。

> GitHub 的 cron 不支持严格“每 5 天”，所以用每日检查 + 日期闸门实现；定时任务只会在默认分支上生效。

## GitHub Actions

`Actions → Build CMCC-A10 → Run workflow`

输入：

- `channel`：`both` / `stable` / `dev`，默认 `both`
- `release`：`yes` / `no`，默认 `yes`
- `source_commit`：可选，完整 40 位 SHA；留空追分支最新。`channel=both` 时必须留空

`release=yes` 时 stable 发 Latest、dev 发 Pre-release；`release=no` 只上传 Actions Artifact。发布后自动保留最近 10 个 stable、5 个 dev，更旧的 Release 连同 tag 一起删掉。

构建缓存（ccache / dl）在保存前会先检查临时空间，保存后再用 GitHub API 回查 key 确认真的入库；只有确认成功才删旧缓存。缓存保存或校验失败只影响下一轮速度，不会让 Release 这一步被跳过。

## 本地编译

要求 Linux x86_64、非 root、至少 25GB 空闲磁盘（建议 40GB 以上）。

```sh
./scripts/build.sh --channel stable --release no
./scripts/build.sh --channel dev --release no
```

常用参数：

```text
--channel stable|dev
--release yes|no
--source-commit <40位SHA>
--jobs <n>
--src-dir <源码目录>
--no-update          编当前源码树，不更新、不打补丁
--config-only        只生成 .config
--clean              编译前 make clean
```

产物在 `build/dist/<channel>/`。`verify.sh` 会在编译后检查设备 profile、镜像文件名、manifest 关键包和 stock 镜像混入。

## 刷机

当前设备已经是 U-Boot 布局：

- 正常升级：LuCI → 系统 → 备份/升级 → 刷 `*-squashfs-sysupgrade.itb`。
- 刷坏/起不来：上电 1~2 秒后按住 reset，进 U-Boot 恢复页刷 `*-initramfs-recovery.itb`。
- 回退：刷上一个 Release 的 `sysupgrade.itb`。

**不要刷** `preloader.bin` / `bl31-uboot.fip`。这两个只留在 Actions Artifact 的 `bootloader/` 里，串口救砖时才用；Release 主附件不放，避免误刷。

## Vantage 主题

- Fork：`https://github.com/luanmuc/luci-theme-vantage`
- 固定版本：`v1.2.2`，定义在 `configs/vantage.feed`
- 包：`luci-theme-vantage`、`luci-app-vantage`，中文翻译包一并编入
- 默认主题：`files/etc/uci-defaults/zzzz-vantage-theme` 在首次启动时把 `luci.main.mediaurlbase` 设为 `/luci-static/vantage`

要升级主题：在我们的 fork 里打新 tag，然后改 `configs/vantage.feed` 的 `;v1.2.2`，重新编译。

侧栏默认是展开的（图标 + 文字）：构建时 `scripts/patch-vantage-rail-default.py` 把首次访问的默认值改成 `pinned`，用户主动收起会记成 `collapsed`。上游改了这段锚点会直接构建失败，不会静默失效。

## Turbo ACC（网络加速）

- 前端：`luci-app-turboacc`，来自 `chenmozhijin/turboacc` 的 `luci` 分支，由 `scripts/fetch-upstream.sh` 固定 commit 拉取；菜单在“网络 → Turbo ACC”
- 只编前端，不带 Shortcut-FE：SFE 需要额外内核 hack 和替换过的 firewall4/nftables，本机没有 SFE 驱动；页面上保留 Flow Offload / FullCone / BBR 三项
- 默认值（`files/etc/config/turboacc`）：`sw_flow=1`、`hw_flow=0`、`sfe_flow=0`、`fullcone_nat=1`、`fullcone6=0`、`bbr_cca=1`
- MT7981 在主线内核里没有 nft 硬件分流，`hw_flow` 保持 0；FullCone 由 `kmod-nft-fullcone` + ImmortalWrt 自带的 firewall4 fullcone 补丁提供
- 页面依赖 `luci-compat` / `luci-lua-runtime`（Lua CBI），这两个包会作为依赖自动装入

## 内存释放

- 包：`luci-app-ramfree`，来自 ImmortalWrt 官方 luci feed，是 ucode 原生应用（不是 Lua），不需要额外依赖
- 菜单：状态 → 释放内存；点一下执行 `sync && echo 3 > /proc/sys/vm/drop_caches`，然后回到概览页
- 它清的是 page cache / dentry / inode 缓存，不会动正在运行的程序占用的内存；所以按钮点完“已用”会掉一截，但可用内存主要看 Available，别指望它解决真实的内存压力
- 没有常驻进程、没有定时任务，装上不占运行资源

## zram 压缩内存

- 包：`zram-swap` + `kmod-zram`，OpenWrt 自带；开机由 `/etc/init.d/zram`（START=15）建一个 zram 块设备当 swap
- 默认大小是 `MemTotal / 2`，A10 的 256MB 机器约 120MB；压缩算法默认 `lzo`，压缩比通常 2–3 倍
- 也就是说实际相当于多出 200–300MB 可换出的空间，比“释放内存”按钮对内存压力更有用；代价是换出/换入要烧一点 CPU
- 想改大小或算法（`lz4` 需要内核带 `kmod-lib-lz4`）：

```sh
uci set system.@system[0].zram_size_mb='160'
uci set system.@system[0].zram_comp_algo='lz4'
uci commit system
/etc/init.d/zram restart
```

- 看效果：`/etc/init.d/zram status`（压缩比、实际占用），或 `cat /proc/swaps`

## AdGuard Home

按 TK 作者的原版布局构建：

- `adguardhome-core` 只安装 core：`/usr/bin/AdGuardHome/AdGuardHome`
- `luci-app-adguardhome-tk` 是唯一的服务管理器，使用 `/etc/config/AdGuardHome` 和 `/etc/init.d/AdGuardHome`
- 不要再选官方 `adguardhome` 包；它还会安装 `/etc/init.d/adguardhome` 和 `/etc/config/adguardhome`，会变成两套服务

默认配置：

- `files/etc/config/AdGuardHome` 已设置 `enabled=1`、`redirect=dnsmasq-upstream`
- `files/etc/AdGuardHome.yaml` 已内置 DNS 3053、管理页 3000、admin/admin
- 过滤规则：AdGuard DNS filter、anti-AD、EasyList China，每 24 小时更新
- 上游：DNSPod / AliDNS DoH，带 223.5.5.5、119.29.29.29 兜底
- 53 端口仍由 dnsmasq 负责，dnsmasq 转发到 AdGuardHome 的 3053；不会直接抢 53
- 默认管理页：`http://192.168.1.1:3000`，首次登录后请立即改密码

升级时 `/etc/AdGuardHome.yaml` 和 `/etc/config/AdGuardHome` 会按 OpenWrt 配置保留规则保留，不会被新镜像覆盖。

## Web 终端（ttyd）

- `ttyd` 默认启用，绑定 `@lan` 的 `7681` 端口，LuCI 的“终端”页直接内嵌 `http://192.168.1.1:7681`。
- 首次登录 root 没有密码时，LAN 内任何人都能打开这个终端并拿到 root shell。请在第一台设备接入前设置 root 密码；不需要终端时，执行：

```sh
uci set ttyd.@ttyd[0].enable='0'
uci commit ttyd
/etc/init.d/ttyd stop
/etc/init.d/ttyd disable
```

## Release 资产

- `*-squashfs-sysupgrade.itb`
- `*-initramfs-recovery.itb`
- `sha256sums`
- `build-info.txt`
- `config.buildinfo`
- `*.manifest`

`build-info.txt` 记录：构建仓库 commit、源码 repo/branch/commit、各 feed commit、Vantage commit、内核版本、编译时间、workflow run 链接。

## 注意

- NAND 容量尚未由颗粒丝印最终确认（128M / 256M）。第一版只出最小系统；刷入后用 `ubinfo -a`、`df -h`、`cat /proc/mtd` 确认实际空间。
- 只支持 `cmcc_a10-ubootmod`，不要刷入 `cmcc_a10-stock` 布局。
- 默认地址 `192.168.1.1`，首次登录无密码，进入 LuCI 后立即设置。
- 本项目是个人构建，不是 ImmortalWrt 官方发行版。

## License

MIT。ImmortalWrt、LuCI、Vantage 的版权与许可证归各自项目所有。
