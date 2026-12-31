#!/usr/bin/env bash
#
# Fetch package sources straight from their native upstream repositories.
#
# This deliberately does NOT use luanmuc/openwrt-plugins.  The plugin repo is
# only an inventory/reference; firmware builds should pull from the original
# author's repository (or the official ImmortalWrt feeds for packages that are
# already there).
#
# Usage: scripts/fetch-upstream.sh <source-tree>

set -euo pipefail

SRC_DIR="${1:?source directory}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CACHE="$REPO_ROOT/build/upstream-cache"

die() { echo "fetch-upstream: $*" >&2; exit 1; }
info() { echo -e "\033[1;32m==>\033[0m $*"; }

[ -d "$SRC_DIR/package" ] || die "not an OpenWrt source tree: $SRC_DIR"
mkdir -p "$CACHE" "$SRC_DIR/package"

fetch_repo() {
	local name="$1" url="$2" commit="$3" dir="$CACHE/$1"

	if [ ! -d "$dir/.git" ]; then
		info "克隆上游 $name"
		git clone --filter=blob:none "$url" "$dir"
	fi
	if ! git -C "$dir" fetch --depth 1 origin "$commit" >/dev/null 2>&1; then
		git -C "$dir" fetch origin >/dev/null 2>&1 || true
	fi
	git -C "$dir" checkout --detach "$commit" >/dev/null
}

copy_tree() {
	local src="$1" dst="$2"
	rm -rf "$dst"
	mkdir -p "$dst"
	# Keep the source tree small; these are CI/build artefacts, docs, or
	# editor leftovers.  In particular luci-app-oaf upstream contains a Vim
	# swap file (176 KB) that must never end up in the firmware.
	tar -C "$src" \
		--exclude=.git --exclude=.github --exclude=dist \
		--exclude=tests --exclude=docs \
		--exclude='*.swp' --exclude='*.swo' --exclude='*~' \
		--exclude=.DS_Store \
		-cf - . | tar -C "$dst" -xf -
}

# Native upstream repositories, pinned to the commits we reviewed.
fetch_repo openappfilter https://github.com/destan19/OpenAppFilter.git \
	282ea051b10a4c0ffc67037d631793b655c50b9d
# Pinned release: v2.9.0-1 (2026-12-28).  Adds YAML config overwrite
# protection, core update/restore verification, and plugin version /
# update notices in LuCI.
fetch_repo adguardhome-tk https://github.com/w9315273/luci-app-adguardhome.git \
	5cdf89399c14c5ebc372bd9b8eaa799583d02ea0
# LuCI 26 requires every required module's factory to return a baseclass
# subclass.  The 2.1.0-r3 snapshots returned a plain object from kit.js, which
# makes every view requiring it fail with "factory yields invalid constructor".
# Pinned releases: systools 2.2.0-r7, jianguoyun 2.1.0-r11.
# 2026-12-10: fixes for update-page version comparison, slow WebDAV transfers
# hanging for 30 minutes, and leftover packages after a failed download.
fetch_repo systools https://github.com/luanmuc/luci-app-systools.git \
	b725d85af0b578ac2a57e8bad0ac448fc6d6c00c
fetch_repo jianguoyun https://github.com/luanmuc/luci-app-jianguoyun-backup.git \
	d73f811b4a6c42e53c5ed91d879a0c1bfd359c0e
# Turbo ACC only ships the LuCI frontend (Flow Offload / FullCone / BBR).
# Shortcut-FE needs extra kernel hacks and the patched firewall4/nftables from
# add_turboacc.sh, which we deliberately do not apply: ImmortalWrt's firewall4
# and nftables already carry the fullcone patch, and MT7981 has no SFE driver.
fetch_repo turboacc https://github.com/chenmozhijin/turboacc.git \
	530092c532839efb96e9f328d34dbf3adff4b557

# OAF consists of the LuCI app, the userspace daemon and the kernel module.
# The backend/kernel module are already packaged in the official ImmortalWrt
# packages feed (net/open-app-filter); only pull the LuCI app from upstream to
# avoid defining kmod-oaf twice.
rm -rf "$SRC_DIR/package/oaf" "$SRC_DIR/package/open-app-filter"
copy_tree "$CACHE/openappfilter/luci-app-oaf" "$SRC_DIR/package/luci-app-oaf"

copy_tree "$CACHE/adguardhome-tk" "$SRC_DIR/package/luci-app-adguardhome-tk"

# Follow the TK author's original layout: the LuCI app owns the service and
# expects the core at /usr/bin/AdGuardHome/AdGuardHome.  packages/adguardhome-core
# installs exactly that file; the official OpenWrt adguardhome package is not
# selected because it would add a second init/config pair.
AGH_TK="$SRC_DIR/package/luci-app-adguardhome-tk"
if [ -d "$AGH_TK/root" ]; then
	# A10's WAN is the DSA port "wan", not "eth0".  The wrong interface name
	# makes the optional DNS redirect rule apply to the wrong side.
	sed -i "s/list wan_ifname 'eth0'/list wan_ifname 'wan'/" \
		"$AGH_TK/root/etc/config/AdGuardHome"
fi

copy_tree "$REPO_ROOT/packages/adguardhome-core" "$SRC_DIR/package/adguardhome-core"

copy_tree "$CACHE/systools" "$SRC_DIR/package/luci-app-systools"
copy_tree "$CACHE/jianguoyun" "$SRC_DIR/package/luci-app-jianguoyun-backup"
copy_tree "$CACHE/turboacc/luci-app-turboacc" "$SRC_DIR/package/luci-app-turboacc"

# DDNSTO has no open source: these local package definitions download the
# official Koolcenter ipk and unpack it at build time.
copy_tree "$REPO_ROOT/packages/ddnsto" "$SRC_DIR/package/ddnsto"
copy_tree "$REPO_ROOT/packages/luci-app-ddnsto" "$SRC_DIR/package/luci-app-ddnsto"

info "上游包已就位：OAF / AdGuardHome-TK + core / SysTools / 坚果云 / Turbo ACC / DDNSTO"
