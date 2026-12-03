#
# DDNSTO / 易有云内网穿透客户端
#
# 官方只发布闭源 ipk，没有源码。这里直接从 Koolcenter 官方地址拉取
# 4.2.8 的 aarch64 包并在构建时解包，不再经过 openwrt-plugins。
#

include $(TOPDIR)/rules.mk

PKG_NAME:=ddnsto
PKG_VERSION:=4.2.8
PKG_RELEASE:=1

PKG_SOURCE:=ddnsto_aarch64.ipk
PKG_SOURCE_URL:=https://fw.koolcenter.com/binary/ddnsto/openwrt/lite/4.2.8
PKG_HASH:=f400d53e82b4ad83da42e05b8561e3a92afbaca21f228fb994d2a5ed659474a7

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

define Package/ddnsto
  SECTION:=net
  CATEGORY:=Network
  TITLE:=DDNSTO reverse proxy client (official prebuilt)
  URL:=https://www.ddnsto.com/
  DEPENDS:=+libc
endef

define Package/ddnsto/description
  DDNSTO reverse proxy client. Installs the official prebuilt aarch64 binary
  from Koolcenter; no source is published by the vendor.
endef

define Package/ddnsto/conffiles
/etc/config/ddnsto
endef

define Package/ddnsto/install
	$(CP) $(PKG_BUILD_DIR)/data/. $(1)/
endef

$(eval $(call BuildPackage,ddnsto))
