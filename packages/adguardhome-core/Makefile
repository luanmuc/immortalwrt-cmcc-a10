#
# AdGuard Home core binary, official upstream release.
#
# This package intentionally installs ONLY the core binary:
#   /usr/bin/AdGuardHome/AdGuardHome
#
# luci-app-adguardhome-tk (w9315273/luci-app-adguardhome) owns the service,
# configuration and core updater.  It expects this exact directory layout, so
# the firmware must not install the official OpenWrt adguardhome package here:
# that package also ships its own init/config and would create a second
# service manager.
#

include $(TOPDIR)/rules.mk

PKG_NAME:=adguardhome-core
PKG_VERSION:=1.0.0
PKG_RELEASE:=1

PKG_SOURCE:=AdGuardHome_linux_arm64.tar.gz
PKG_SOURCE_URL:=https://github.com/AdguardTeam/AdGuardHome/releases/download/v$(PKG_VERSION)
PKG_HASH:=f5c331d29580726179d3119c0464ddacd6fdcd487a0a9e108532f58fdf772604
PKG_BUILD_DIR:=$(BUILD_DIR)/adguardhome-core-$(PKG_VERSION)

PKG_LICENSE:=GPL-3.0-only
PKG_LICENSE_FILES:=AdGuardHome/LICENSE.txt
PKG_MAINTAINER:=AdGuard Team <https://github.com/AdguardTeam/AdGuardHome>

# The release asset is a prebuilt aarch64 binary.  Keep the package tied to
# the only architecture this repository builds for.
PKGARCH:=aarch64_cortex-a53

include $(INCLUDE_DIR)/package.mk

define Package/adguardhome-core
  SECTION:=net
  CATEGORY:=Network
  TITLE:=AdGuard Home core binary (official prebuilt)
  URL:=https://github.com/AdguardTeam/AdGuardHome
  DEPENDS:=+ca-bundle
  CONFLICTS:=adguardhome
endef

define Package/adguardhome-core/description
  Official AdGuard Home aarch64 core binary for the TK LuCI app.

  This package does NOT install an init script or /etc/config entry.  The
  service is managed exclusively by luci-app-adguardhome-tk.
endef

define Build/Prepare
	rm -rf $(PKG_BUILD_DIR)
	mkdir -p $(PKG_BUILD_DIR)
	tar -xzf $(DL_DIR)/$(PKG_SOURCE) -C $(PKG_BUILD_DIR)
endef

define Build/Compile
endef

define Package/adguardhome-core/install
	$(INSTALL_DIR) $(1)/usr/bin/AdGuardHome
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/AdGuardHome/AdGuardHome \
		$(1)/usr/bin/AdGuardHome/AdGuardHome
endef

$(eval $(call BuildPackage,adguardhome-core))
