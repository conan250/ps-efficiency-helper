#!/bin/bash
# 编译 PS效率助手.app 到 ./build 目录
set -e
cd "$(dirname "$0")"

APP_NAME="PS效率助手"
APP="build/${APP_NAME}.app"
SIGN_IDENTITY="${SIGN_IDENTITY:-PS Helper Local Signing}"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> 编译"
swiftc -O Source/PSHelper.swift -o "$APP/Contents/MacOS/PSHelper" \
    -framework Cocoa -framework ApplicationServices

cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

echo "==> 签名（$SIGN_IDENTITY）"
if security find-certificate -c "$SIGN_IDENTITY" >/dev/null 2>&1; then
    codesign --force --sign "$SIGN_IDENTITY" --identifier local.chen.pshelper "$APP"
else
    echo "!! 没找到证书 \"$SIGN_IDENTITY\"，改用 ad-hoc 签名（每次重新编译都需要重新授权）"
    codesign --force --sign - --identifier local.chen.pshelper "$APP"
fi

echo "==> 完成：$APP"