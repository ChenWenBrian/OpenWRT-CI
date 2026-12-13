#!/bin/bash
# SPDX-License-Identifier: MIT
# Copyright (C) 2026 VIKINGYFY

#移除luci-app-attendedsysupgrade
find ./feeds/luci/collections/ -type f -name "Makefile" -exec sed -i "/attendedsysupgrade/d" {} +
#修改默认主题
find ./feeds/luci/collections/ -type f -name "Makefile" -exec sed -i "s/luci-theme-bootstrap/luci-theme-$WRT_THEME/g" {} +
#修改immortalwrt.lan关联IP
find ./feeds/luci/modules/luci-mod-system/ -type f -name "flash.js" -exec sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" {} +
#添加编译日期标识
find ./feeds/luci/modules/luci-mod-status/ -type f -name "10_system.js" -exec sed -i "s/(\(luciversion || ''\))/(\1) + (' \/ $WRT_MARK-$WRT_DATE')/g" {} +

#修改默认WIFI账号密码
WIFI_UC="./package/network/config/wifi-scripts/files/lib/wifi/mac80211.uc"
ROUTER_TOOL="./package/emortal/luci-app-router-tool/root/etc/config/router-tool"
for file in "$ROUTER_TOOL" "$WIFI_UC"; do
	[[ "${WRT_CONFIG^^}" == ZN-M2-* ]] && break
	[ -f "$file" ] && sed -i "s/ssid '.*'/ssid '$WRT_SSID'/g; s/key '.*'/key '$WRT_WORD'/g" "$file"
done

CFG_FILE="./package/base-files/files/bin/config_generate"
#修改默认IP地址
sed -i "s/192\.168\.[0-9]*\.[0-9]*/$WRT_IP/g" $CFG_FILE
#修改默认主机名
sed -i "s/hostname='.*'/hostname='$WRT_NAME'/g" $CFG_FILE

#配置文件修改
echo "CONFIG_PACKAGE_luci=y" >> ./.config
echo "CONFIG_LUCI_LANG_zh_Hans=y" >> ./.config
echo "CONFIG_PACKAGE_luci-theme-$WRT_THEME=y" >> ./.config
echo "CONFIG_PACKAGE_luci-app-$WRT_THEME=y" >> ./.config
echo "CONFIG_PACKAGE_luci-app-$WRT_THEME-config=y" >> ./.config

#引入私有扩展配置
if [ -f "$GITHUB_WORKSPACE/Config/PRIVATE.txt" ]; then
	echo "Applying private configurations from PRIVATE.txt..."
	cat $GITHUB_WORKSPACE/Config/PRIVATE.txt >> ./.config
fi

#手动调整的插件
if [ -n "$WRT_PACKAGE" ]; then
	echo -e "$WRT_PACKAGE" >> ./.config
fi

#仅在ZN-M2有无线固件(WIFI-YES)中安装无线驱动切换命令
if [[ "${WRT_CONFIG^^}" == "ZN-M2-WIFI-YES" ]]; then
	install -D -m 0755 "$GITHUB_WORKSPACE/Scripts/wifi-driver.sh" ./files/usr/bin/wifi-driver
	echo "ZN-M2 WiFi driver switch command installed!"
fi

#使用官方静态版ttyd覆盖打包（规避上游libwebsockets兼容bug，不改动上游源码）
if [[ "$WRT_TEST" != "true" ]] && grep -qE '^CONFIG_PACKAGE_(luci-app-ttyd|ttyd)=y' ./.config; then
	TTYD_VER="1.7.7"
	TTYD_ARCH=""
	TTYD_SHA256=""
	case "${WRT_TARGET,,}" in
		qualcommax|mediatek|airoha|rockchip)
			TTYD_ARCH="aarch64"
			TTYD_SHA256="b38acadd89d1d396a0f5649aa52c539edbad07f4bc7348b27b4f4b7219dd4165"
			;;
		x86)
			TTYD_ARCH="x86_64"
			TTYD_SHA256="8a217c968aba172e0dbf3f34447218dc015bc4d5e59bf51db2f2cd12b7be4f55"
			;;
	esac
	if [ -n "$TTYD_ARCH" ]; then
		TTYD_URL="https://github.com/tsl0922/ttyd/releases/download/${TTYD_VER}/ttyd.${TTYD_ARCH}"
		TTYD_TMP="$(mktemp)"
		echo "Downloading static ttyd ${TTYD_VER} (${TTYD_ARCH})..."
		if ! curl -fsSL --retry 3 --retry-delay 2 -o "$TTYD_TMP" "$TTYD_URL"; then
			rm -f "$TTYD_TMP"
			echo "ERROR: Failed to download static ttyd from $TTYD_URL" >&2
			exit 1
		fi
		if ! echo "${TTYD_SHA256}  ${TTYD_TMP}" | sha256sum -c -; then
			rm -f "$TTYD_TMP"
			echo "ERROR: SHA256 mismatch for static ttyd (${TTYD_ARCH})" >&2
			exit 1
		fi
		install -D -m 0755 "$TTYD_TMP" ./files/usr/bin/ttyd
		rm -f "$TTYD_TMP"
		echo "Static ttyd ${TTYD_VER} (${TTYD_ARCH}) installed to ./files/usr/bin/ttyd!"
	fi
fi

#高通平台调整
DTS_PATH="./target/linux/qualcommax/dts/"
if [[ "${WRT_TARGET^^}" == *"QUALCOMMAX"* ]]; then
	#无WIFI配置调整Q6大小
	if [[ "$WRT_WIFI" == "WIFI-NO" ]]; then
		find $DTS_PATH -type f ! -iname '*nowifi*' -exec sed -i 's/ipq\(6018\|8074\).dtsi/ipq\1-nowifi.dtsi/g' {} +
		echo "qualcommax set up nowifi successfully!"
	fi
fi
