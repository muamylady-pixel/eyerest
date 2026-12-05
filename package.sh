#!/bin/bash
# 生成 Release 压缩包（GitHub Releases 用）
set -euo pipefail
cd "$(dirname "$0")"

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Info.plist)
APP="$HOME/Applications/EyeRest.app"

if [ ! -d "$APP" ]; then
  echo "未找到 $APP，请先运行 ./build.sh" >&2
  exit 1
fi

DIST="dist"
rm -rf "$DIST"
mkdir -p "$DIST"
ditto --norsrc --noextattr "$APP" "$DIST/EyeRest.app"
xattr -cr "$DIST/EyeRest.app" 2>/dev/null || true
ditto -c -k --norsrc --keepParent "$DIST/EyeRest.app" "$DIST/EyeRest-$VERSION.zip"
PKGROOT=$(mktemp -d)
mkdir -p "$PKGROOT/Applications"
ditto --norsrc --noextattr "$APP" "$PKGROOT/Applications/EyeRest.app"
chmod -R a+rX "$PKGROOT"   # 安装器会把属主改为 root，必须保证普通用户可读（否则图标/配置读不到）
xattr -cr "$PKGROOT/Applications/EyeRest.app" 2>/dev/null || true
pkgbuild --root "$PKGROOT" --identifier com.eyerest.reminder --version "$VERSION" --install-location / "$DIST/EyeRest-$VERSION.pkg" >/dev/null
rm -rf "$PKGROOT"
echo "✅ 已生成：$DIST/EyeRest-$VERSION.zip"
echo "✅ 已生成：$DIST/EyeRest-$VERSION.pkg"
