#!/bin/bash
# 构建 WiFiSwitch.app、内嵌的 wifiswitch-helper 以及可分发 zip。
# 用法：./scripts/build-app.sh

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info-App.plist)"
ARCH_NAME="$(uname -m)"
APP="$ROOT/dist/WiFiSwitch.app"
ZIP="$ROOT/dist/WiFiSwitch-${VERSION}-macOS-${ARCH_NAME}.zip"

# 所有 SwiftPM/Clang 缓存都放在工作区内，避免依赖用户目录的权限和缓存状态。
mkdir -p "$ROOT/.build/tmp" "$ROOT/.build/cache/clang" "$ROOT/.build/cache/swift" \
         "$ROOT/.build/swiftpm-cache" "$ROOT/.build/config" "$ROOT/.build/security"
export TMPDIR="$ROOT/.build/tmp"
export CLANG_MODULE_CACHE_PATH="$ROOT/.build/cache/clang"
export SWIFTPM_MODULECACHE_OVERRIDE="$ROOT/.build/cache/swift"

# 本包没有任何外部依赖，只编译本地源码。--disable-sandbox 让构建在该工作区环境
# （以及只安装了 Command Line Tools、没有完整 Xcode 的机器）中也能稳定运行。
SWIFT_FLAGS=(
    --disable-sandbox
    --scratch-path "$ROOT/.build"
    --cache-path "$ROOT/.build/swiftpm-cache"
    --config-path "$ROOT/.build/config"
    --security-path "$ROOT/.build/security"
)

if [[ ! -f Resources/AppIcon.icns || ! -f Resources/MenuBarIcon.png ]]; then
    echo "图标资源缺失，正在生成…"
    swift scripts/generate-icons.swift
fi

echo "==> 构建 WiFiSwitch（release）"
swift build -c release "${SWIFT_FLAGS[@]}" --product WiFiSwitch

echo "==> 构建 wifiswitch-helper（release）"
swift build -c release "${SWIFT_FLAGS[@]}" --product wifiswitch-helper

BIN_DIR="$ROOT/.build/release"
if [[ ! -x "$BIN_DIR/WiFiSwitch" || ! -x "$BIN_DIR/wifiswitch-helper" ]]; then
    echo "错误：找不到编译产物，请检查 $BIN_DIR。" >&2
    exit 1
fi

case "$APP" in
    "$ROOT"/dist/*.app) ;;
    *) echo "错误：不安全的输出路径：$APP" >&2; exit 1 ;;
esac

echo "==> 组装 WiFiSwitch.app"
/bin/rm -rf -- "$APP"
/bin/mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

/usr/bin/install -m 755 "$BIN_DIR/WiFiSwitch" "$APP/Contents/MacOS/WiFiSwitch"
/usr/bin/install -m 755 "$BIN_DIR/wifiswitch-helper" "$APP/Contents/Resources/wifiswitch-helper"
/usr/bin/install -m 644 Resources/Info-App.plist "$APP/Contents/Info.plist"
/usr/bin/install -m 644 Resources/MenuBarIcon.png "$APP/Contents/Resources/MenuBarIcon.png"
/usr/bin/install -m 644 Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
/usr/bin/install -m 755 Resources/install-helper.command "$APP/Contents/Resources/install-helper.command"
/usr/bin/install -m 755 Resources/uninstall-helper.command "$APP/Contents/Resources/uninstall-helper.command"
/usr/bin/install -m 644 Resources/com.wifiswitch.helper.plist "$APP/Contents/Resources/com.wifiswitch.helper.plist"
/usr/bin/printf 'APPL????' > "$APP/Contents/PkgInfo"

/usr/bin/plutil -lint "$APP/Contents/Info.plist" >/dev/null
/usr/bin/plutil -lint "$APP/Contents/Resources/com.wifiswitch.helper.plist" >/dev/null

if command -v /usr/bin/codesign >/dev/null 2>&1; then
    echo "==> 对助手和 App 做本机 ad-hoc 签名"
    /usr/bin/codesign --force --sign - --identifier com.wifiswitch.helper \
        "$APP/Contents/Resources/wifiswitch-helper" >/dev/null
    /usr/bin/codesign --force --sign - "$APP" >/dev/null
    /usr/bin/codesign --verify --deep --strict "$APP"
else
    echo "提示：未找到 codesign，将跳过签名。Apple Silicon 上未签名的二进制可能无法运行。"
fi

echo "==> 生成分发压缩包"
/bin/rm -f -- "$ZIP"
/usr/bin/ditto -c -k --keepParent "$APP" "$ZIP"

echo
echo "构建完成："
echo "  App:  $APP"
echo "  Zip:  $ZIP"
echo
echo "首次使用：打开 App → 点击“安装后台助手” → 在终端中输入管理员密码。"
echo "提示：这是本机 ad-hoc 签名，未经过 Apple 公证；拷贝到其他 Mac 时可能需要在 Finder 中右键“打开”。"
