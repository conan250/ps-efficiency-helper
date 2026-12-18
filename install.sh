#!/bin/bash
# 把 build/PS效率助手.app 安装到 /Applications 并注册开机自启
set -e
cd "$(dirname "$0")"

APP_NAME="PS效率助手"
APP="build/${APP_NAME}.app"
TARGET="/Applications/${APP_NAME}.app"
LABEL="local.chen.pshelper"
PLIST="$HOME/Library/LaunchAgents/${LABEL}.plist"

if [ ! -d "$APP" ]; then
    echo "还没编译，先运行 ./build.sh"
    exit 1
fi

echo "==> 停止正在运行的实例"
launchctl bootout "gui/$(id -u)/${LABEL}" 2>/dev/null || true
pkill -f "${TARGET}/Contents/MacOS/PSHelper" 2>/dev/null || true
sleep 1

echo "==> 安装到 /Applications"
rm -rf "$TARGET"
cp -R "$APP" "$TARGET"

echo "==> 注册开机自启"
mkdir -p "$HOME/Library/LaunchAgents"
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>${LABEL}</string>
    <key>ProgramArguments</key>
    <array>
        <string>${TARGET}/Contents/MacOS/PSHelper</string>
    </array>
    <key>RunAtLoad</key>
    <true/>
    <key>KeepAlive</key>
    <true/>
    <key>LimitLoadToSessionType</key>
    <string>Aqua</string>
</dict>
</plist>
EOF

launchctl bootstrap "gui/$(id -u)" "$PLIST"
sleep 2

echo "==> 已启动"
echo "首次安装请到「系统设置 → 隐私与安全性 → 系统与 App 保护覆盖」（旧版本叫「辅助功能」）里允许 ${APP_NAME}"