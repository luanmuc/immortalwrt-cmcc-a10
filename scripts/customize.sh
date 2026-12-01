#!/usr/bin/env bash
#
# Prepare a freshly checked-out OpenWrt tree:
#   - copy our files/ overlay into the tree
#   - write /etc/a10-build-info so the running router can show what it is
#
# This script is called by scripts/build.sh after the source reset and before
# feeds are installed.

set -euo pipefail

SRC_DIR="${1:?source directory}"
CHANNEL="${2:?channel}"
BRANCH="${3:?branch}"
SOURCE_COMMIT="${4:-}"

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

die() { echo "customize: $*" >&2; exit 1; }
info() { echo -e "\033[1;32m==>\033[0m $*"; }

[ -d "$SRC_DIR/.git" ] || die "not a git tree: $SRC_DIR"
[ -f "$REPO_ROOT/files/etc/uci-defaults/zzzz-vantage-theme" ] || \
	die "missing files/etc/uci-defaults/zzzz-vantage-theme"

info "copy files/ overlay"
mkdir -p "$SRC_DIR/files"
cp -a "$REPO_ROOT/files/." "$SRC_DIR/files/"
chmod +x "$SRC_DIR/files/etc/uci-defaults/"* 2>/dev/null || true

BUILD_REPO_COMMIT="$(git -C "$REPO_ROOT" rev-parse HEAD 2>/dev/null || echo unknown)"
SOURCE_SHA="$(git -C "$SRC_DIR" rev-parse HEAD)"
SOURCE_DATE="$(git -C "$SRC_DIR" show -s --format=%cd --date=iso-strict HEAD)"
BUILD_TIME="$(TZ=Asia/Shanghai date '+%Y-%m-%d %H:%M:%S %Z')"

if [ -n "${GITHUB_REPOSITORY:-}" ] && [ -n "${GITHUB_RUN_ID:-}" ]; then
	WORKFLOW_RUN="${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}"
else
	WORKFLOW_RUN="local"
fi

mkdir -p "$SRC_DIR/files/etc"
cat > "$SRC_DIR/files/etc/a10-build-info" <<EOF
CMCC-A10 ImmortalWrt build
==========================
Build repository : https://github.com/luanmuc/immortalwrt-cmcc-a10
Build commit     : ${BUILD_REPO_COMMIT}
Channel          : ${CHANNEL}
Source repository: https://github.com/immortalwrt/immortalwrt.git
Source branch    : ${BRANCH}
Source commit    : ${SOURCE_SHA}
Source date      : ${SOURCE_DATE}
Build time       : ${BUILD_TIME}
Workflow run     : ${WORKFLOW_RUN}
Config files     : configs/common.config configs/device/cmcc-a10-ubootmod.config configs/${CHANNEL}.config
Theme            : Vantage, from https://github.com/luanmuc/luci-theme-vantage.git
EOF
chmod 644 "$SRC_DIR/files/etc/a10-build-info"

info "source ${SOURCE_SHA:0:12} on ${BRANCH}; overlay ready"
