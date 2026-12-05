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
cp -R "$APP" "$DIST/EyeRest.app"
ditto -c -k --sequesterRsrc --keepParent "$DIST/EyeRest.app" "$DIST/EyeRest-$VERSION.zip"
echo "✅ 已生成：$DIST/EyeRest-$VERSION.zip"
