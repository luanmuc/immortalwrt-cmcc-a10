#!/usr/bin/env bash
#
# Artifact-level checks. This is the safety net that replaces a pinned
# upstream baseline: if OpenWrt's master/openwrt-25.12 changes the A10
# profile, drops the ubootmod image, or the wrong layout gets built, fail
# before anything is packaged or released.

set -euo pipefail

SRC_DIR="${1:?source directory}"
OUT="$SRC_DIR/bin/targets/mediatek/filogic"

fail() { echo "verify: $*" >&2; exit 1; }
info() { echo -e "\033[1;32m==>\033[0m $*"; }

[ -d "$OUT" ] || fail "output directory not found: $OUT"
[ -f "$OUT/profiles.json" ] || fail "profiles.json not found in $OUT"

info "check profiles.json"
python3 - "$OUT/profiles.json" <<'PY'
import json
import sys

path = sys.argv[1]
with open(path, encoding="utf-8") as fh:
    data = json.load(fh)

profiles = data.get("profiles") or {}
prof = profiles.get("cmcc_a10-ubootmod")
if not prof:
    sys.exit("verify: profiles.json has no cmcc_a10-ubootmod profile")

if "cmcc,a10-ubootmod" not in (prof.get("supported_devices") or []):
    sys.exit("verify: supported_devices does not contain cmcc,a10-ubootmod")

prefix = prof.get("image_prefix") or ""
if "cmcc_a10-ubootmod" not in prefix:
    sys.exit("verify: image_prefix is %r" % prefix)

device_packages = prof.get("device_packages") or []
for pkg in ("kmod-mt7981-firmware", "mt7981-wo-firmware"):
    if pkg not in device_packages:
        sys.exit("verify: device_packages is missing %s" % pkg)

names = [img.get("name", "") for img in (prof.get("images") or [])]
for needle in (
    "cmcc_a10-ubootmod-squashfs-sysupgrade.itb",
    "cmcc_a10-ubootmod-initramfs-recovery.itb",
):
    if not any(needle in name for name in names):
        sys.exit("verify: profile images do not contain %s" % needle)

print("  profile: cmcc_a10-ubootmod")
print("  supported: cmcc,a10-ubootmod")
print("  images: %s" % ", ".join(names))
PY

info "check image files"
SYS_COUNT="$(find "$OUT" -maxdepth 1 -type f -name '*cmcc_a10-ubootmod-squashfs-sysupgrade.itb' | wc -l)"
REC_COUNT="$(find "$OUT" -maxdepth 1 -type f -name '*cmcc_a10-ubootmod-initramfs-recovery.itb' | wc -l)"
[ "$SYS_COUNT" -eq 1 ] || fail "expected exactly one ubootmod sysupgrade.itb, found $SYS_COUNT"
[ "$REC_COUNT" -eq 1 ] || fail "expected exactly one ubootmod recovery.itb, found $REC_COUNT"

if find "$OUT" -maxdepth 1 -type f -name '*cmcc_a10-stock*' | grep -q .; then
	fail "stock-layout image found in the output; this repository must only build cmcc_a10-ubootmod"
fi

info "check manifest packages"
MANIFEST="$(find "$OUT" -maxdepth 1 -type f -name '*.manifest' | head -n1)"
[ -n "$MANIFEST" ] || fail "no *.manifest in $OUT"

for pkg in luci firewall4 uboot-envtools mtd fstools; do
	grep -q "^${pkg} " "$MANIFEST" || fail "manifest is missing ${pkg}"
done
for prefix in dnsmasq odhcpd ppp wpad; do
	grep -q "^${prefix}" "$MANIFEST" || fail "manifest is missing a ${prefix} package"
done

info "check AdGuardHome single service"
grep -q '^adguardhome-core ' "$MANIFEST" || \
	fail "manifest is missing adguardhome-core"
if grep -q '^adguardhome ' "$MANIFEST"; then
	fail "manifest still contains the official adguardhome package"
fi

# Inspect the staging rootfs before it is packed into the FIT.  The TK app is
# the only service manager; the official package must not contribute files.
ROOTFS=""
for d in "$SRC_DIR"/build_dir/target-*/root-*; do
	[ -d "$d" ] || continue
	if [ -e "$d/usr/bin/AdGuardHome/AdGuardHome" ]; then
		ROOTFS="$d"
		break
	fi
done
[ -n "$ROOTFS" ] || fail "cannot find AdGuardHome core in staging rootfs"
[ -x "$ROOTFS/usr/bin/AdGuardHome/AdGuardHome" ] || \
	fail "AdGuardHome core is missing or not executable at /usr/bin/AdGuardHome/AdGuardHome"
[ -f "$ROOTFS/etc/init.d/AdGuardHome" ] || \
	fail "TK AdGuardHome init is missing"
[ -f "$ROOTFS/etc/config/AdGuardHome" ] || \
	fail "TK AdGuardHome config is missing"
for f in \
	etc/init.d/adguardhome \
	etc/config/adguardhome \
	etc/rc.d/S19adguardhome \
	etc/uci-defaults/adguardhome; do
	if [ -e "$ROOTFS/$f" ] || [ -L "$ROOTFS/$f" ]; then
		fail "official adguardhome service file is present: /$f"
	fi
done
echo "  core: /usr/bin/AdGuardHome/AdGuardHome; service: TK only"

info "check AdGuardHome default config"
[ -f "$ROOTFS/etc/AdGuardHome.yaml" ] || \
	fail "default /etc/AdGuardHome.yaml is missing"
grep -q '^schema_version: 32$' "$ROOTFS/etc/AdGuardHome.yaml" || \
	fail "default AdGuardHome.yaml has unexpected schema_version"
grep -q '^  port: 3053$' "$ROOTFS/etc/AdGuardHome.yaml" || \
	fail "default AdGuardHome.yaml is not using DNS port 3053"
grep -q 'anti-ad.net/easylist.txt' "$ROOTFS/etc/AdGuardHome.yaml" || \
	fail "default AdGuardHome.yaml is missing anti-AD filter"
grep -q 'easylistchina.txt' "$ROOTFS/etc/AdGuardHome.yaml" || \
	fail "default AdGuardHome.yaml is missing EasyList China filter"
grep -q "option enabled '1'" "$ROOTFS/etc/config/AdGuardHome" || \
	fail "default AdGuardHome UCI config is not enabled"
grep -q "option redirect 'dnsmasq-upstream'" "$ROOTFS/etc/config/AdGuardHome" || \
	fail "default AdGuardHome UCI config is not using dnsmasq-upstream"
grep -q "option httpport '3000'" "$ROOTFS/etc/config/AdGuardHome" || \
	fail "default AdGuardHome UCI config has unexpected HTTP port"
echo "  default: enabled, dnsmasq-upstream, port 3053, filters present"

info "check ttyd default enabled"
[ -f "$ROOTFS/etc/config/ttyd" ] || \
	fail "default /etc/config/ttyd is missing"
grep -q "option enable '1'" "$ROOTFS/etc/config/ttyd" || \
	fail "default ttyd UCI config is not enabled"
grep -q "option interface '@lan'" "$ROOTFS/etc/config/ttyd" || \
	fail "default ttyd UCI config is not bound to @lan"
grep -q "option port '7681'" "$ROOTFS/etc/config/ttyd" || \
	fail "default ttyd UCI config has unexpected port"
grep -q "option command '/bin/login'" "$ROOTFS/etc/config/ttyd" || \
	fail "default ttyd command is not /bin/login"
echo "  default: enabled, @lan, port 7681, /bin/login"

TTYD_DEFAULT="$SRC_DIR/files/etc/uci-defaults/98-ttyd-safe-default"
[ -f "$TTYD_DEFAULT" ] || \
	fail "ttyd first-boot default script is missing"
grep -q "enable='1'" "$TTYD_DEFAULT" || \
	fail "ttyd first-boot default does not enable the service"
if grep -q "enable='0'" "$TTYD_DEFAULT"; then
	fail "ttyd first-boot default still disables the service"
fi

info "check Turbo ACC defaults"
[ -f "$ROOTFS/etc/config/turboacc" ] || \
	fail "default /etc/config/turboacc is missing"
grep -q "option sw_flow '1'" "$ROOTFS/etc/config/turboacc" || \
	fail "Turbo ACC is not enabling software flow offload"
grep -q "option hw_flow '0'" "$ROOTFS/etc/config/turboacc" || \
	fail "Turbo ACC enables hardware offload, which MT7981 cannot do without HNAT"
grep -q "option sfe_flow '0'" "$ROOTFS/etc/config/turboacc" || \
	fail "Turbo ACC enables Shortcut-FE, which is not built"
grep -q "option bbr_cca '1'" "$ROOTFS/etc/config/turboacc" || \
	fail "Turbo ACC does not enable BBR"
[ -x "$ROOTFS/etc/init.d/turboacc" ] || \
	fail "Turbo ACC init script is missing"
[ -f "$ROOTFS/usr/lib/lua/luci/controller/turboacc.lua" ] || \
	fail "Turbo ACC Lua controller is missing (luci-compat/luasrc not installed)"
for mod in nft_flow_offload tcp_bbr nft_fullcone; do
	if ! ls "$ROOTFS"/lib/modules/*/"$mod".ko >/dev/null 2>&1; then
		fail "kernel module $mod is missing from the rootfs"
	fi
done
echo "  turboacc: sw_flow=1, hw_flow=0, sfe=0, fullcone=1, bbr=1; modules present"

info "check RAM release app"
for f in \
	"$ROOTFS/usr/share/luci/menu.d/luci-app-ramfree.json" \
	"$ROOTFS/usr/share/rpcd/acl.d/luci-app-ramfree.json" \
	"$ROOTFS/usr/share/ucode/luci/controller/ramfree.uc"; do
	[ -f "$f" ] || fail "内存释放插件缺少文件: $f"
done
echo "  ramfree: menu + acl + ucode controller present"

info "check zram swap"
[ -x "$ROOTFS/etc/init.d/zram" ] || fail "zram init script is missing"
[ -e "$ROOTFS/etc/rc.d/S15zram" ] || fail "zram is not enabled at boot (no rc.d/S15zram)"
ls "$ROOTFS"/lib/modules/*/zram.ko >/dev/null 2>&1 || \
	fail "kmod-zram (zram.ko) is missing from the rootfs"
echo "  zram: init script + boot symlink + zram.ko present"

# 翻译包在 defconfig 里可能只到 m；真正的判据是 lmo 进了 rootfs。
info "check Chinese translations"
for lmo in turboacc.zh-cn.lmo AdGuardHome.zh-cn.lmo; do
	[ -f "$ROOTFS/usr/lib/lua/luci/i18n/$lmo" ] || \
		fail "缺少中文翻译 $lmo（翻译包没进镜像）"
done
echo "  i18n: turboacc / AdGuardHome zh-cn lmo present"

info "check LuCI kit modules return baseclass subclasses"
for kit in \
	"$ROOTFS/www/luci-static/resources/systools/kit.js" \
	"$ROOTFS/www/luci-static/resources/jianguoyun/kit.js"; do
	[ -f "$kit" ] || \
		fail "LuCI kit module is missing: $kit"
	grep -q "require baseclass" "$kit" || \
		fail "LuCI kit module does not require baseclass: $kit"
	grep -q "return baseclass.extend" "$kit" || \
		fail "LuCI kit module does not return a baseclass subclass: $kit"
	if grep -qE '^return[[:space:]]*\{' "$kit"; then
		fail "LuCI kit module returns a plain object (LuCI 26 factory error): $kit"
	fi
done
echo "  kit modules: baseclass subclasses"

info "check config.buildinfo"
if [ -f "$OUT/config.buildinfo" ]; then
	grep -q '^CONFIG_TARGET_DEVICE_mediatek_filogic_DEVICE_cmcc_a10-ubootmod=y' "$OUT/config.buildinfo" \
		|| fail "config.buildinfo does not select cmcc_a10-ubootmod"
	if grep -q '^CONFIG_TARGET_DEVICE_mediatek_filogic_DEVICE_cmcc_a10-stock=y' "$OUT/config.buildinfo"; then
		fail "config.buildinfo still selects cmcc_a10-stock"
	fi
else
	echo "  config.buildinfo not present; skipping config check"
fi

info "OK: cmcc_a10-ubootmod artifacts look correct"
