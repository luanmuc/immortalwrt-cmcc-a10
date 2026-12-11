#!/usr/bin/env bash
#
# Local build entry point. The same script is used by GitHub Actions.
#
#   ./scripts/build.sh --channel stable --release no
#   ./scripts/build.sh --channel dev --release no
#
# Design notes:
#   - Official source only, shallow clone, no source fork.
#   - stable = openwrt-25.12, dev = master, both track the branch tip.
#   - No upstream.lock. The actual commit is written to build-info.txt and
#     the release assets, so an old build can always be reproduced by SHA.
#   - patches/ and files/ are reapplied on every fresh build.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO_URL="https://github.com/immortalwrt/immortalwrt.git"
STABLE_BRANCH="openwrt-25.12"
DEV_BRANCH="master"

# LLVM-BPF 只负责把 bridger 的 eBPF 对象编出来，版本固定 21.1.6。
# 从源码编一次要 60 分钟以上，直接用 ImmortalWrt 官方同版本预编译包。
LLVM_BPF_VERSION="21.1.6"
LLVM_BPF_ARCHIVE="llvm-bpf-${LLVM_BPF_VERSION}.Linux-x86_64.tar.zst"
LLVM_BPF_URL="https://downloads.immortalwrt.org/releases/25.12-SNAPSHOT/targets/mediatek/filogic/${LLVM_BPF_ARCHIVE}"
LLVM_BPF_SHA256="45c69e1860465213ea54ff4b51b75c1e6f3fde923468237cdff9bab5c9eba770"

CHANNEL="stable"
RELEASE="yes"
SOURCE_COMMIT=""
JOBS=""
SRC_DIR=""
DO_UPDATE=1
CONFIG_ONLY=0
CLEAN=0

die() { echo "错误: $*" >&2; exit 1; }
info() { echo -e "\033[1;32m==>\033[0m $*"; }
warn() { echo -e "\033[1;33m警告:\033[0m $*" >&2; }

usage() {
	cat <<'EOF'
用法: ./scripts/build.sh [选项]

  --channel stable|dev   构建通道，默认 stable
                         stable -> openwrt-25.12
                         dev    -> master
  --release yes|no       仅用于标记；实际发布由 workflow 决定，默认 yes
  --source-commit <SHA>  固定源码 commit（完整 40 位），留空追分支最新
  --jobs <n>             并行度，默认按内存自动计算
  --src-dir <路径>       源码树位置，默认 build/openwrt-<channel>
  --no-update            编当前源码树，不更新、不打补丁
  --config-only          只生成 .config，不编译
  --clean                编译前 make clean（保留工具链）
  -h, --help             显示帮助
EOF
}

ensure_llvm_bpf_prebuilt() {
	local version archive cache_dir tmp

	version="$(sed -n 's/^PKG_VERSION:=//p' "$SRC_DIR/tools/llvm-bpf/Makefile" 2>/dev/null | head -n1)"
	if [ "$version" != "$LLVM_BPF_VERSION" ]; then
		warn "源码 LLVM-BPF 版本 ${version:-unknown} 与预编译 ${LLVM_BPF_VERSION} 不一致，回退源码编译"
		return 0
	fi

	if [ -x "$SRC_DIR/llvm-bpf/bin/clang" ] && [ -f "$SRC_DIR/llvm-bpf/.llvm-version" ]; then
		info "复用已有预编译 LLVM-BPF $version"
		return 0
	fi

	if ! command -v zstd >/dev/null 2>&1; then
		warn "缺少 zstd，无法解压预编译 LLVM-BPF，回退源码编译"
		return 0
	fi

	cache_dir="$REPO_ROOT/build/cache"
	archive="$cache_dir/$LLVM_BPF_ARCHIVE"
	mkdir -p "$cache_dir"

	if [ ! -f "$archive" ]; then
		tmp="$archive.tmp.$$"
		info "下载预编译 LLVM-BPF $version"
		if ! curl -fL --retry 3 --retry-delay 2 --connect-timeout 20 --max-time 600 -o "$tmp" "$LLVM_BPF_URL"; then
			rm -f "$tmp"
			warn "预编译 LLVM-BPF 下载失败，回退源码编译"
			return 0
		fi
		if ! echo "$LLVM_BPF_SHA256  $tmp" | sha256sum -c - >/dev/null 2>&1; then
			rm -f "$tmp"
			warn "预编译 LLVM-BPF SHA256 校验失败，回退源码编译"
			return 0
		fi
		mv "$tmp" "$archive"
	fi

	if ! echo "$LLVM_BPF_SHA256  $archive" | sha256sum -c - >/dev/null 2>&1; then
		rm -f "$archive"
		warn "缓存中的预编译 LLVM-BPF 校验失败，回退源码编译"
		return 0
	fi

	rm -rf "$SRC_DIR/llvm-bpf" "$SRC_DIR/llvm-bpf-${version}.Linux-x86_64"
	if ! tar --zstd -xf "$archive" -C "$SRC_DIR"; then
		warn "解压预编译 LLVM-BPF 失败，回退源码编译"
		return 0
	fi
	if [ ! -x "$SRC_DIR/llvm-bpf/bin/clang" ]; then
		warn "预编译 LLVM-BPF 缺少 clang，回退源码编译"
		return 0
	fi
	info "预编译 LLVM-BPF 就绪: $(sed -n '1p' "$SRC_DIR/llvm-bpf/.llvm-version" 2>/dev/null || echo "$version")"
}

while [ $# -gt 0 ]; do
	case "$1" in
		--channel)         CHANNEL="${2:?缺少通道}"; shift 2 ;;
		--release)         RELEASE="${2:?缺少 yes/no}"; shift 2 ;;
		--source-commit)   SOURCE_COMMIT="${2-}"; shift 2 ;;
		--jobs)            JOBS="${2:?缺少并行度}"; shift 2 ;;
		--src-dir)         SRC_DIR="${2:?缺少路径}"; shift 2 ;;
		--no-update)       DO_UPDATE=0; shift ;;
		--config-only)     CONFIG_ONLY=1; shift ;;
		--clean)           CLEAN=1; shift ;;
		-h|--help)         usage; exit 0 ;;
		*)                 usage >&2; die "未知选项: $1" ;;
	esac
done

case "$CHANNEL" in
	stable) BRANCH="$STABLE_BRANCH" ;;
	dev)    BRANCH="$DEV_BRANCH" ;;
	*)      die "不支持的通道: $CHANNEL（可选 stable|dev）" ;;
esac

case "$RELEASE" in
	yes|no) ;;
	*) die "不支持的 release: $RELEASE（可选 yes|no）" ;;
esac

if [ -n "$SOURCE_COMMIT" ] && ! [[ "$SOURCE_COMMIT" =~ ^[0-9a-fA-F]{40}$ ]]; then
	die "source-commit 必须是完整 40 位 SHA"
fi

# ---------------------------------------------------------------- 环境检查

[ "$(uname -s)" = "Linux" ] || die "只支持 Linux"
[ "$(id -u)" -ne 0 ] || die "不要用 root 运行"
for c in git make gcc python3 curl tar; do
	command -v "$c" >/dev/null || die "缺少 $c"
done

# 两棵源码树并排编译时，残留的 STAGING_DIR / PKG_CONFIG_PATH 会把另一棵树
# 的 host 库链进来。这里一律清掉。
unset STAGING_DIR STAGING_DIR_HOST STAGING_DIR_TOOLCHAIN PKG_CONFIG_PATH PKG_CONFIG_LIBDIR 2>/dev/null || true

MEM_MB="$(awk '/MemTotal/{print int($2/1024)}' /proc/meminfo)"
[ -n "$MEM_MB" ] || MEM_MB=10240
SAFE_JOBS=$(( (MEM_MB - 2048) / 1200 ))
if [ "$SAFE_JOBS" -lt 2 ]; then SAFE_JOBS=2; fi
if [ "$SAFE_JOBS" -gt 8 ]; then SAFE_JOBS=8; fi

if [ -z "$JOBS" ]; then
	JOBS="$SAFE_JOBS"
else
	case "$JOBS" in
		''|*[!0-9]*) die "--jobs 必须是正整数" ;;
	esac
	if [ "$JOBS" -lt 1 ]; then die "--jobs 必须大于 0"; fi
	if [ "$JOBS" -gt "$SAFE_JOBS" ]; then
		warn "指定的 -j$JOBS 超过内存建议值 $SAFE_JOBS（${MEM_MB}MB）"
	fi
fi

if [ -z "$SRC_DIR" ]; then
	SRC_DIR="$REPO_ROOT/build/openwrt-$CHANNEL"
fi
mkdir -p "$(dirname "$SRC_DIR")"

CHECK_DIR="$SRC_DIR"
[ -d "$CHECK_DIR" ] || CHECK_DIR="$(dirname "$SRC_DIR")"
AVAIL_GB=$(( $(df -Pk "$CHECK_DIR" | awk 'NR==2{print $4}') / 1024 / 1024 ))
if [ "$AVAIL_GB" -lt 25 ]; then
	die "$CHECK_DIR 只剩 ${AVAIL_GB}GB，至少需要 40GB"
elif [ "$AVAIL_GB" -lt 40 ]; then
	warn "$CHECK_DIR 只剩 ${AVAIL_GB}GB，建议 40GB 以上"
fi

info "通道 $CHANNEL ／ 分支 $BRANCH ／ release $RELEASE ／ -j$JOBS"
info "源码 $SRC_DIR"

# ---------------------------------------------------------------- 源码

if [ ! -d "$SRC_DIR/.git" ]; then
	info "浅克隆官方源码"
	mkdir -p "$SRC_DIR"
	git -C "$SRC_DIR" init -q
	git -C "$SRC_DIR" remote add origin "$REPO_URL"
	if [ -n "$SOURCE_COMMIT" ]; then
		git -C "$SRC_DIR" fetch --depth 1 origin "$SOURCE_COMMIT"
	else
		git -C "$SRC_DIR" fetch --depth 1 origin "$BRANCH"
	fi
	git -C "$SRC_DIR" checkout -q --detach FETCH_HEAD
else
	git -C "$SRC_DIR" remote get-url origin >/dev/null 2>&1 || \
		git -C "$SRC_DIR" remote add origin "$REPO_URL"

	if [ "$DO_UPDATE" = "1" ]; then
		info "更新源码到远端最新"
		if [ -n "$SOURCE_COMMIT" ]; then
			git -C "$SRC_DIR" fetch --depth 1 origin "$SOURCE_COMMIT"
		else
			git -C "$SRC_DIR" fetch --depth 1 origin "$BRANCH"
		fi
		git -C "$SRC_DIR" reset --hard FETCH_HEAD
		# 保留 build_dir/staging_dir/dl/.ccache 做增量；其余未跟踪文件清掉，
		# 避免上一次的 patches 或 files 覆盖残留。
		git -C "$SRC_DIR" clean -fdx \
			-e build_dir -e staging_dir -e dl -e .ccache
	else
		info "保持当前源码树（--no-update）"
	fi
fi

cd "$SRC_DIR"
git --no-pager log -1 --date=short --format='    HEAD: %h %cd %s'

# ---------------------------------------------------------------- 补丁

if [ "$DO_UPDATE" = "1" ]; then
	for patch_dir in "$REPO_ROOT/patches/common" "$REPO_ROOT/patches/$CHANNEL"; do
		[ -d "$patch_dir" ] || continue
		for patch in "$patch_dir"/*.patch; do
			[ -e "$patch" ] || continue
			info "打补丁 $(basename "$patch")"
			git -C "$SRC_DIR" apply --check "$patch" || \
				die "补丁无法应用: $patch"
			git -C "$SRC_DIR" apply "$patch"
		done
	done
fi

# ---------------------------------------------------------------- 覆盖文件

bash "$REPO_ROOT/scripts/customize.sh" "$SRC_DIR" "$CHANNEL" "$BRANCH" "$SOURCE_COMMIT"

# 第三方插件直接从原生上游拉取并放进 package/，不经过 openwrt-plugins。
bash "$REPO_ROOT/scripts/fetch-upstream.sh" "$SRC_DIR"

# ---------------------------------------------------------------- feeds

cd "$SRC_DIR"
[ -f feeds.conf ] || cp feeds.conf.default feeds.conf
VANTAGE_LINE="$(grep -v '^[[:space:]]*#' "$REPO_ROOT/configs/vantage.feed" | grep -v '^[[:space:]]*$' | head -n1)"
[ -n "$VANTAGE_LINE" ] || die "configs/vantage.feed 为空"
grep -q '^src-git vantage ' feeds.conf || echo "$VANTAGE_LINE" >> feeds.conf

if [ "$DO_UPDATE" = "1" ]; then
	info "更新 feeds"
	./scripts/feeds update -a
fi
info "安装 feeds"
./scripts/feeds install -a

# Vantage 的侧栏默认展开是构建期补丁：改 feed 里的主题源码，锚点找不到
# 直接失败。放在 feeds update 之后，避免 feed 更新把改动冲掉。
python3 "$REPO_ROOT/scripts/patch-vantage-rail-default.py" "$SRC_DIR" || \
	die "Vantage 侧栏默认值补丁失败"

# ---------------------------------------------------------------- 配置

# 预编译 LLVM-BPF 必须在 defconfig 之前就位，Kconfig 才会自动选
# BPF_TOOLCHAIN_PREBUILT；下载或校验失败则自动回退源码编译。
ensure_llvm_bpf_prebuilt

info "生成 .config"
cat "$REPO_ROOT/configs/common.config" \
	"$REPO_ROOT/configs/device/cmcc-a10-ubootmod.config" \
	"$REPO_ROOT/configs/$CHANNEL.config" > .config

# DEVEL 必须在 defconfig 前打开，否则 CCACHE 符号不可见，defconfig 会把它
# 当无效行删掉，并在后续 make 时留下 "configuration is out of sync"。
grep -q '^CONFIG_DEVEL=y' .config || echo 'CONFIG_DEVEL=y' >> .config
grep -q '^CONFIG_CCACHE=y' .config || echo 'CONFIG_CCACHE=y' >> .config
if [ -x "$SRC_DIR/llvm-bpf/bin/clang" ]; then
	grep -q '^CONFIG_BPF_TOOLCHAIN_PREBUILT=y' .config || \
		echo 'CONFIG_BPF_TOOLCHAIN_PREBUILT=y' >> .config
fi

if ! make defconfig 2>&1 | tee "$SRC_DIR/defconfig.log"; then
	echo "---- defconfig 失败，最后 30 行 ----" >&2
	tail -30 "$SRC_DIR/defconfig.log" >&2
	die "make defconfig 失败，见上面的 Kconfig 报错"
fi

# 双保险：如果 Kconfig 仍把 CCACHE 吞了，补写后重新同步一次。
if ! grep -q '^CONFIG_CCACHE=y' .config; then
	warn "defconfig 未保留 CONFIG_CCACHE，补写后重新同步"
	echo 'CONFIG_DEVEL=y' >> .config
	echo 'CONFIG_CCACHE=y' >> .config
	if [ -x "$SRC_DIR/llvm-bpf/bin/clang" ]; then
		grep -q '^CONFIG_BPF_TOOLCHAIN_PREBUILT=y' .config || \
			echo 'CONFIG_BPF_TOOLCHAIN_PREBUILT=y' >> .config
	fi
	make defconfig 2>&1 | tee -a "$SRC_DIR/defconfig.log"
fi

grep -q '^CONFIG_CCACHE=y' .config || die "defconfig 后 CONFIG_CCACHE 丢失"
grep -q '^CONFIG_DEVEL=y' .config || die "defconfig 后 CONFIG_DEVEL 丢失"
if [ -x "$SRC_DIR/llvm-bpf/bin/clang" ] && \
	! grep -qE '^CONFIG_(BPF_TOOLCHAIN_PREBUILT|USE_LLVM_PREBUILT)=y' .config; then
	warn "预编译 LLVM-BPF 已就绪，但 Kconfig 未选中 PREBUILT，本轮可能仍会源码编译 LLVM"
fi

grep -q '^CONFIG_TARGET_DEVICE_mediatek_filogic_DEVICE_cmcc_a10-ubootmod=y' .config || \
	die "defconfig 后设备符号丢失: cmcc_a10-ubootmod"
if grep -q '^CONFIG_TARGET_DEVICE_mediatek_filogic_DEVICE_cmcc_a10-stock=y' .config; then
	die "defconfig 后仍选中了 cmcc_a10-stock，本仓库只允许 ubootmod"
fi

for pkg in luci-theme-vantage luci-app-vantage; do
	grep -q "^CONFIG_PACKAGE_${pkg}=y" .config || \
		die "Vantage 包 ${pkg} 未选中，检查 configs/vantage.feed 是否被 feeds 识别"
done
for pkg in luci-i18n-vantage-zh-cn luci-i18n-vantage-theme-zh-cn; do
	grep -q "^CONFIG_PACKAGE_${pkg}=y" .config || \
		warn "中文翻译包 ${pkg} 未选中，界面可能仍是英文"
done

# 这些是本次明确要求带上的界面插件；任何一个被 Kconfig 静默丢掉都直接失败。
# 翻译包的 -zh-cn 后缀来自 LUCI_LC_ALIAS.zh_Hans，个别分支只会生成 -zh_Hans，
# 两个名字都算选中。
pkg_enabled() {
	grep -q "^CONFIG_PACKAGE_$1=y" .config
}
# 翻译包在部分分支上只能到 m；镜像里是否真的装上，交给 verify.sh 查 .lmo。
pkg_present() {
	grep -qE "^CONFIG_PACKAGE_$1=(y|m)$" .config
}
dump_config_context() {
	local pkg="$1"
	echo "---- .config 里与 ${pkg} 相关的项 ----" >&2
	grep -iE "${pkg}|turboacc|i18n-vantage" .config >&2 || true
	echo "---- turboacc po 目录 ----" >&2
	ls -l "$SRC_DIR/package/luci-app-turboacc/po" >&2 2>/dev/null || true
	echo "---- 生成的 Kconfig 里的 turboacc 项 ----" >&2
	grep -c "PACKAGE_luci-i18n-turboacc" "$SRC_DIR/tmp/.config-package.in" 2>/dev/null >&2 || true
	echo "---- 语言开关 ----" >&2
	grep -E "^CONFIG_LUCI_LANG_zh_Hans" .config >&2 || true
	echo "---- defconfig 里的 Kconfig 报错 ----" >&2
	grep -iE "recursive dependency|error:" "$SRC_DIR/defconfig.log" 2>/dev/null | head -20 >&2 || true
}
for pkg in \
	luci-app-filemanager luci-app-ttyd ttyd \
	luci-theme-argon \
	luci-app-systools luci-app-jianguoyun-backup luci-app-ramfree \
	zram-swap \
	luci-app-turboacc luci-i18n-turboacc-zh-cn \
	luci-app-adguardhome-tk luci-i18n-adguardhome-tk-zh-cn adguardhome-core \
	ddnsto luci-app-ddnsto \
	luci-app-oaf appfilter kmod-oaf; do
	if pkg_enabled "$pkg"; then
		continue
	fi
	# 翻译包的另一种命名（没有 zh-cn 别名时的分支）
	if [ "${pkg%-zh-cn}" != "$pkg" ] && pkg_present "${pkg%-zh-cn}-zh_Hans"; then
		continue
	fi
	if [ "${pkg%-zh-cn}" != "$pkg" ] && pkg_present "$pkg"; then
		continue
	fi
	dump_config_context "$pkg"
	die "插件 ${pkg} 未选中，检查上游 feed 或 fetch-upstream.sh"
done

# Only the TK service is allowed.  The official adguardhome package also
# installs /etc/init.d/adguardhome and /etc/config/adguardhome, which would
# create a second manager competing for port 53.  Keep it out of the image.
if grep -q '^CONFIG_PACKAGE_adguardhome=y' .config; then
	die "官方 adguardhome 包被选中；只允许 adguardhome-core + luci-app-adguardhome-tk"
fi

# iStoreOS 大首页和商店已按要求移除，不能再被依赖悄悄带回来。
for pkg in luci-app-quickstart quickstart luci-app-store luci-app-homestyle; do
	if grep -q "^CONFIG_PACKAGE_${pkg}=y" .config; then
		die "已移除的插件 ${pkg} 又被选中"
	fi
done

grep -E '^CONFIG_PACKAGE_(luci-theme-vantage|luci-app-vantage)=' .config

if [ "$CONFIG_ONLY" = "1" ]; then
	info "只生成配置，不编译: $SRC_DIR/.config"
	exit 0
fi

if [ "$CLEAN" = "1" ]; then
	info "make clean"
	make clean
fi

# ---------------------------------------------------------------- 编译

# 闭源 ipk（DDNSTO）只有 Koolcenter 一个源，而且会 403/限流；buildroot 的
# 下载不带重试，一次失败就整轮终止。这里先按包 Makefile 里的 URL/HASH 带
# 重试预取，校验通过后 make download 直接跳过。
prefetch_pkg() {
	local mk="$1" file url hash
	file=$(sed -n 's/^PKG_SOURCE:=//p' "$mk" | head -1)
	url=$(sed -n 's/^PKG_SOURCE_URL:=//p' "$mk" | head -1)
	hash=$(sed -n 's/^PKG_HASH:=//p' "$mk" | head -1)
	[ -n "$file" ] && [ -n "$url" ] && [ -n "$hash" ] || return 0
	mkdir -p dl
	if [ -s "dl/$file" ] && [ "$(sha256sum "dl/$file" | cut -d" " -f1)" = "$hash" ]; then
		return 0
	fi
	rm -f "dl/$file" "dl/$file.part"
	local i
	for i in 1 2 3 4 5; do
		if curl -fsSL --retry 2 --retry-delay 5 --retry-all-errors \
			-A "immortalwrt-cmcc-a10-build" -o "dl/$file.part" "$url/$file"; then
			mv "dl/$file.part" "dl/$file"
			break
		fi
		warn "$file 下载失败（第 $i 次），10 秒后重试"
		sleep 10
	done
	[ -s "dl/$file" ] || die "无法下载 $file"
	[ "$(sha256sum "dl/$file" | cut -d" " -f1)" = "$hash" ] || \
		die "$file 哈希与 Makefile 不一致，上游可能又重发了"
}
prefetch_pkg "$REPO_ROOT/packages/ddnsto/Makefile"
prefetch_pkg "$REPO_ROOT/packages/luci-app-ddnsto/Makefile"

info "下载软件包源码"
make download -j16
find dl -size -1024c -delete 2>/dev/null || true

export CCACHE_DIR="$SRC_DIR/.ccache"
export CCACHE_MAXSIZE="${CCACHE_MAXSIZE:-2G}"
mkdir -p "$CCACHE_DIR"
ccache -z >/dev/null 2>&1 || true

mkdir -p "$REPO_ROOT/build"
LOG="$REPO_ROOT/build/${CHANNEL}-$(date +%Y%m%d-%H%M%S).log"
info "开始编译，-j$JOBS，详细日志 $LOG"
# CONFIG_GDB 在 Kconfig 里是 hidden default y，写 .config 改不掉；
# 这里用命令行变量覆盖，跳过不需要的 toolchain/gdb（约 4 分半）。
if make -j"$JOBS" V=s CONFIG_GDB= >"$LOG" 2>&1; then
	info "编译完成，日志尾部"
	tail -25 "$LOG" || true
else
	warn "并行编译失败，先看错误摘要，再单线程重试"
	grep -nE '(^|[^A-Za-z])(Error [0-9]|error:|fatal error|undefined reference|\*\*\* \[)' "$LOG" | head -40 || true
	tail -200 "$LOG" || true
	if make -j1 V=sc CONFIG_GDB= >>"$LOG" 2>&1; then
		warn "单线程重试通过，判定为并行竞争"
	else
		die "编译失败，完整日志: $LOG"
	fi
fi

bash "$REPO_ROOT/scripts/verify.sh" "$SRC_DIR"

# ---------------------------------------------------------------- 产物

OUT="$SRC_DIR/bin/targets/mediatek/filogic"
DIST="$REPO_ROOT/build/dist/$CHANNEL"
rm -rf "$DIST"
mkdir -p "$DIST/bootloader"

SYS="$(find "$OUT" -maxdepth 1 -type f -name '*cmcc_a10-ubootmod-squashfs-sysupgrade.itb' | head -n1)"
REC="$(find "$OUT" -maxdepth 1 -type f -name '*cmcc_a10-ubootmod-initramfs-recovery.itb' | head -n1)"
MAN="$(find "$OUT" -maxdepth 1 -type f -name '*.manifest' | head -n1)"
[ -n "$SYS" ] || die "找不到 sysupgrade.itb"
[ -n "$REC" ] || die "找不到 recovery.itb"
[ -n "$MAN" ] || die "找不到 manifest"

cp "$SYS" "$DIST/"
cp "$REC" "$DIST/"
cp "$MAN" "$DIST/"
if [ -f "$OUT/config.buildinfo" ]; then
	cp "$OUT/config.buildinfo" "$DIST/config.buildinfo"
else
	cp "$SRC_DIR/.config" "$DIST/config.buildinfo"
fi

# Bootloader files are deliberately not release assets. Keep them in the
# Actions artifact for serial recovery only.
find "$OUT" -maxdepth 1 -type f -name '*cmcc_a10-ubootmod-preloader.bin' -exec cp {} "$DIST/bootloader/" \;
find "$OUT" -maxdepth 1 -type f -name '*cmcc_a10-ubootmod-bl31-uboot.fip' -exec cp {} "$DIST/bootloader/" \;

BUILD_REPO_COMMIT="$(git -C "$REPO_ROOT" rev-parse HEAD 2>/dev/null || echo unknown)"
SOURCE_SHA="$(git -C "$SRC_DIR" rev-parse HEAD)"
SOURCE_DATE="$(git -C "$SRC_DIR" show -s --format=%cd --date=iso-strict HEAD)"
KERNEL="$(awk '/^kernel - /{print $3; exit}' "$MAN" | sed 's/~.*//')"
VANTAGE_REF="$(sed -n 's/.*\.git;\(.*\)$/\1/p' "$REPO_ROOT/configs/vantage.feed" | head -n1)"
[ -n "$VANTAGE_REF" ] || VANTAGE_REF="main"
VANTAGE_SHA="$(git -C "$SRC_DIR/feeds/vantage" rev-parse HEAD 2>/dev/null || echo unknown)"
if [ -n "${GITHUB_REPOSITORY:-}" ] && [ -n "${GITHUB_RUN_ID:-}" ]; then
	WORKFLOW_RUN="${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}"
else
	WORKFLOW_RUN="local"
fi
BUILD_TIME="$(TZ=Asia/Shanghai date '+%Y-%m-%d %H:%M:%S %Z')"

{
	echo "CMCC-A10 ImmortalWrt build"
	echo "=========================="
	echo "Build repository : https://github.com/luanmuc/immortalwrt-cmcc-a10"
	echo "Build commit     : ${BUILD_REPO_COMMIT}"
	echo "Channel          : ${CHANNEL}"
	echo "Source repository: ${REPO_URL}"
	echo "Source branch    : ${BRANCH}"
	echo "Source commit    : ${SOURCE_SHA}"
	echo "Source date      : ${SOURCE_DATE}"
	echo "Kernel           : ${KERNEL}"
	echo "Vantage feed     : https://github.com/luanmuc/luci-theme-vantage.git;${VANTAGE_REF}"
	echo "Vantage commit   : ${VANTAGE_SHA}"
	echo "Build time       : ${BUILD_TIME}"
	echo "Workflow run     : ${WORKFLOW_RUN}"
	echo "Config files     : configs/common.config configs/device/cmcc-a10-ubootmod.config configs/${CHANNEL}.config"
	echo
	echo "Feeds:"
	for d in "$SRC_DIR"/feeds/*; do
		[ -d "$d/.git" ] || continue
		printf '  %-12s %s\n' "$(basename "$d")" "$(git -C "$d" rev-parse HEAD)"
	done
} > "$DIST/build-info.txt"

STAMP="$(date +%Y%m%d)"
RUN_NO="${GITHUB_RUN_NUMBER:-1}"
if [ "$CHANNEL" = "stable" ]; then
	TAG="v25.12-a10.${STAMP}-${RUN_NO}"
	TITLE="CMCC-A10 · ImmortalWrt 25.12 · $(date +%Y-%m-%d)"
else
	TAG="v25.12-dev.${STAMP}-${RUN_NO}"
	TITLE="CMCC-A10 · ImmortalWrt dev · $(date +%Y-%m-%d)"
fi
printf '%s\n' "$TAG" > "$DIST/release-tag.txt"
printf '%s\n' "$TITLE" > "$DIST/release-title.txt"

cat > "$DIST/release-notes.md" <<EOF
CMCC-A10 的 ImmortalWrt ${CHANNEL} 构建，OpenWrt U-Boot 布局。

### 固件信息

| 项目 | 值 |
|---|---|
| 设备 | CMCC-A10（MT7981B + SPI-NAND） |
| 布局 | OpenWrt U-Boot layout（\`cmcc_a10-ubootmod\`） |
| 通道 | \`${CHANNEL}\` |
| 源码 | \`${REPO_URL}\` · \`${BRANCH}\` |
| 源码提交 | \`${SOURCE_SHA}\` |
| 内核 | ${KERNEL} |
| 构建时间 | ${BUILD_TIME} |
| Vantage | \`luanmuc/luci-theme-vantage\` · \`${VANTAGE_REF}\` |
| 构建仓库 | \`luanmuc/immortalwrt-cmcc-a10\` @ \`${BUILD_REPO_COMMIT}\` |

### 刷机

> **当前已经是 U-Boot 布局：**正常升级只刷 \`sysupgrade.itb\`，保留配置。
> **不要刷** \`preloader.bin\` / \`bl31-uboot.fip\`；这两个只在串口救砖时用。

- 系统能进：LuCI → 系统 → 备份/升级 → 刷 \`*-squashfs-sysupgrade.itb\`。
- 刷坏了 / 起不来：上电 1~2 秒后按住 reset，进 U-Boot 恢复页刷 \`*-initramfs-recovery.itb\`。
- 回退：刷上一个 Release 的 \`sysupgrade.itb\`。

### 内置软件包

- LuCI、firewall4、dnsmasq、odhcpd、ppp / pppoe
- MT7981 无线驱动与 firmware、wpad
- Vantage 主题与仪表盘（默认主题）
- Argon 主题、文件管理器、ttyd 网页终端
- AdGuard Home（官方 core 二进制 + luci-app-adguardhome-tk 界面；仅 TK 一套服务）
- OAF 应用过滤（luci-app-oaf + appfilter + kmod-oaf）
- DDNSTO / 易有云内网穿透（官方预编译客户端 + LuCI 界面）
- SysTools、坚果云 WebDAV 备份
- uboot-envtools、mtd、fstools、ethtool
- 完整清单见附件 \`*.manifest\`

### 校验

- 刷机前用 \`sha256sums\` 核对 \`sysupgrade.itb\`。
- \`build-info.txt\` 记录源码 commit、feeds commit、Vantage commit 和 workflow run 链接；要重编同一版，按里面的 commit 拉源码。

### 已知限制

- NAND 容量尚未由颗粒丝印最终确认（128M / 256M）；刷入后用 \`ubinfo -a\`、\`df -h\`、\`cat /proc/mtd\` 确认实际空间。
- 仅支持 \`cmcc_a10-ubootmod\`，不要刷入 \`cmcc_a10-stock\` 布局。
- 默认地址 \`192.168.1.1\`，首次登录无密码，进入 LuCI 后立即设置。
EOF

(
	cd "$DIST"
	sha256sum *.itb *.manifest config.buildinfo build-info.txt > sha256sums
)

info "构建完成: $DIST"
ls -lh "$DIST"
