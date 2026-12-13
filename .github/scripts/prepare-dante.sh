#!/bin/bash
set -euo pipefail

# 在 make clean 后执行。仅正式固件使用 OpenWrt 25.12 的签名 APK。
repo=ChenWenBrian/luci-app-dante
key=luci-app-dante-apk.pem

if ! grep -qx 'CONFIG_USE_APK=y' .config ||
   ! grep -q '^APK_INSTALL_ARGS =' package/Makefile ||
   ! grep -qx '$(curdir)/merge:' package/Makefile; then
	echo "Dante requires the ImmortalWrt APK merge and install rules" >&2
	exit 1
fi

# 只查询一次 latest，避免构建期间发布新版导致主包与翻译版本不一致。
release=$(curl -fsSL --retry 3 "https://api.github.com/repos/$repo/releases/latest")
tag=$(jq -er '.tag_name | select(test("^v[0-9]+\\.[0-9]+\\.[0-9]+$"))' <<< "$release")
version=${tag#v}
url="https://github.com/$repo/releases/download/$tag"
dir="dante-$version"
echo "Installing Dante $tag (OpenWrt 25.12)"
mkdir -p "$dir"
download() {
	curl -fsSL --retry 3 "$url/$1" -o "$dir/$1"
	echo "$2  $dir/$1" | sha256sum -c -
}

# 固定公钥指纹，APK 摘要随发布版本更新。
download "$key" 5ff98f281c73a0f0a960edc6744ed0c5f08f330a0f8165fe20bddef537620500
for package in luci-app-dante luci-i18n-dante-zh-cn; do
	file="$package-$version.apk"
	digest=$(jq -er --arg file "$file" '
		.assets[] | select(.name == $file) | .digest
		| select(test("^sha256:[0-9a-f]{64}$"))
	' <<< "$release") || { echo "Missing APK or SHA-256: $file" >&2; exit 1; }
	download "$file" "${digest#sha256:}"
done
install -Dm644 "$dir/$key" "files/etc/apk/keys/$key"

# 在生成本地索引前用构建出的宿主机 apk 验签，按包名安装以支持后续升级。
grep -qxF 'include $(TOPDIR)/dante.mk' package/Makefile ||
	echo 'include $(TOPDIR)/dante.mk' >> package/Makefile
echo "DANTE_DIR := \$(TOPDIR)/$dir" > dante.mk
cat >> dante.mk <<'EOF'
$(curdir)/merge: PACKAGE_SUBDIRS += $(DANTE_DIR)
APK_INSTALL_ARGS += luci-app-dante luci-i18n-dante-zh-cn

.PHONY: verify-dante
$(curdir)/merge: verify-dante
verify-dante:
	$(STAGING_DIR_HOST)/bin/apk --keys-dir $(TOPDIR)/files/etc/apk/keys verify $(DANTE_DIR)/*.apk
EOF
