#!/bin/bash
# 编译 WhaleSong.xcodeproj（Release）、生成图标并打包到 build/WhaleSong.app
set -euo pipefail
cd "$(dirname "$0")"

# 需要完整 Xcode（SwiftData / SwiftUI 预览宏都由 Xcode 工具链提供）
if [ -d "/Applications/Xcode.app/Contents/Developer" ]; then
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

PROJECT="WhaleSong.xcodeproj"
SCHEME="WhaleSong"
CONFIG="Release"
DERIVED="$PWD/build/DerivedData"
APP_OUT="$PWD/build/WhaleSong.app"
ICON_PATH="WhaleSong/Resources/AppIcon.icns"

echo "==> 生成图标"
ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET"
xcrun swift Tools/make_icon.swift "$ICONSET/icon_1024.png"
cp "$ICONSET/icon_1024.png" build/AppIcon.png 2>/dev/null || {
    mkdir -p build
    cp "$ICONSET/icon_1024.png" build/AppIcon.png
}
for w in 16 32 64 128 256 512; do
    xcrun sips -s format png --resampleWidth "$w" "$ICONSET/icon_1024.png" \
        --out "$ICONSET/icon_${w}x${w}.png" > /dev/null
done
for w in 16 32 128 256 512; do
    x=$((w * 2))
    xcrun sips -s format png --resampleWidth "$x" "$ICONSET/icon_1024.png" \
        --out "$ICONSET/icon_${w}x${w}@2x.png" > /dev/null
done
xcrun iconutil -c icns "$ICONSET" -o "$ICON_PATH"
rm -rf "$(dirname "$ICONSET")"

echo "==> 编译（xcodebuild -configuration ${CONFIG}）"
xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration "$CONFIG" \
    -derivedDataPath "$DERIVED" build 2>&1 | tail -5

echo "==> 打包"
rm -rf "$APP_OUT"
mkdir -p build
cp -R "$DERIVED/Build/Products/$CONFIG/WhaleSong.app" "$APP_OUT"
cp LICENSE "$APP_OUT/Contents/Resources/LICENSE"
codesign --force --deep --sign - "$APP_OUT"

VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_OUT/Contents/Info.plist")
ZIP_OUT="$PWD/build/WhaleSong-${VERSION}.zip"
rm -f "$ZIP_OUT"
ditto -c -k --keepParent "$APP_OUT" "$ZIP_OUT"

echo "✅ 完成：$APP_OUT"
echo "   双击运行：open build/WhaleSong.app"
echo "   安装包：$ZIP_OUT"
