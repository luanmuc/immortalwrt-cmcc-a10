#
# LuCI interface for DDNSTO / 易有云内网穿透
#
# 官方 luci-app-ddnsto.ipk 4.2.8-r4 只有预编译文件，没有独立源码仓库。
# 2026-12-11: 上游在同一 URL 下重发了 4.2.8-r2，旧哈希已失效（约 76KB）。
# 2026-12-22: 上游再次重发为 4.2.8-r4（约 93KB），哈希再次更新。
# 从 Koolcenter 官方地址拉取后在构建时解包。
#

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-ddnsto
PKG_VERSION:=4.2.8
PKG_RELEASE:=4

PKG_SOURCE:=luci-app-ddnsto.ipk
PKG_SOURCE_URL:=https://fw.koolcenter.com/binary/ddnsto/openwrt
PKG_HASH:=514862971d3db40be5c0561c608cd30a629e5bf4ca136989ada59f381368c727

PKG_LICENSE:=Proprietary
PKG_MAINTAINER:=DDNSTO <https://www.ddnsto.com>
PKGARCH:=all

include $(INCLUDE_DIR)/package.mk

define Build/Prepare
	rm -rf $(PKG_BUILD_DIR)
	mkdir -p $(PKG_BUILD_DIR)/data
	tar -xzf $(DL_DIR)/$(PKG_SOURCE) -C $(PKG_BUILD_DIR)
	tar -xzf $(PKG_BUILD_DIR)/data.tar.gz -C $(PKG_BUILD_DIR)/data
endef

define Build/Compile
endef

define Package/luci-app-ddnsto
  SECTION:=luci
  CATEGORY:=LuCI
  SUBMENU:=3. Applications
  TITLE:=LuCI support for DDNSTO
  DEPENDS:=+ddnsto +block-mount +luci-lua-runtime
endef

define Package/luci-app-ddnsto/description
  LuCI web interface for the DDNSTO reverse proxy client.
endef

define Package/luci-app-ddnsto/install
	$(CP) $(PKG_BUILD_DIR)/data/. $(1)/
endef

$(eval $(call BuildPackage,luci-app-ddnsto))
