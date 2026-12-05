#!/bin/bash
# EyeRest 构建脚本：从源码编译并安装到 ~/Applications/EyeRest.app
set -euo pipefail
cd "$(dirname "$0")"

if ! command -v swiftc >/dev/null 2>&1; then
  echo "未找到 swiftc，请先安装 Xcode 命令行工具：xcode-select --install" >&2
  exit 1
fi

APP="$HOME/Applications/EyeRest.app"

echo "==> 准备 app 目录：$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> 复制 Info.plist 与资源"
cp Info.plist "$APP/Contents/Info.plist"
chmod 644 "$APP/Contents/Info.plist"   # pkg 安装后是 root 属主，权限必须是 644 否则 Finder 读不到图标
if [ -f assets/EyeRest.icns ]; then
  rm -f "$APP/Contents/Resources/EyeRest.icns"
  cp assets/EyeRest.icns "$APP/Contents/Resources/"
fi
rm -f "$APP/Contents/Resources/GlassLoud.aiff"   # 1.2 起移除增强版音效
# 收款码图片（左右两张独立大图）
for f in assets/qr-*.png; do
  [ -f "$f" ] && { rm -f "$APP/Contents/Resources/$(basename "$f")"; cp "$f" "$APP/Contents/Resources/"; }
done

echo "==> 编译 main.swift"
swiftc -O -swift-version 5 -o "$APP/Contents/MacOS/EyeRest" main.swift

echo "==> 本地签名（ad-hoc）"
codesign --force --deep -s - "$APP"

echo "✅ 编译完成：$APP"
echo "   重启应用：killall EyeRest 2>/dev/null; open -g -a \"$APP\""
