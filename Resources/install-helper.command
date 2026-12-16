#!/bin/bash
# WiFiSwitch 后台助手安装脚本。
# 在应用内点击“安装后台助手”后，会由“终端”以当前用户身份打开本脚本；
# 脚本随后通过 sudo 获取管理员权限，安装 LaunchDaemon 并启动助手。

set -euo pipefail

LABEL="com.wifiswitch.helper"
HELPER_DST="/Library/PrivilegedHelperTools/com.wifiswitch.helper"
PLIST_DST="/Library/LaunchDaemons/com.wifiswitch.helper.plist"
SUPPORT_DIR="/Library/Application Support/WiFiSwitch"
LOG_PATH="/var/log/wifiswitch-helper.log"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
HELPER_SRC="$SCRIPT_DIR/wifiswitch-helper"
PLIST_SRC="$SCRIPT_DIR/com.wifiswitch.helper.plist"

pause_on_exit() {
    local code=$?
    if [[ -t 0 && "${WIFISWITCH_NO_PAUSE:-0}" != "1" ]]; then
        echo
        read -r -p "按回车键关闭此窗口…" _ || true
    fi
    exit "$code"
}

if [[ $EUID -ne 0 ]]; then
    echo "WiFiSwitch 需要在后台运行一个管理员助手，用来读取 Wi‑Fi 信息并应用你保存的 IPv4 规则。"
    echo "接下来会要求输入你的 Mac 登录密码（输入时不会显示字符），仅用于安装这个后台助手。"
    echo
    exec /usr/bin/sudo /bin/bash "$0"
fi

trap pause_on_exit EXIT

if [[ ! -f "$HELPER_SRC" || ! -x "$HELPER_SRC" ]]; then
    echo "错误：找不到可执行的助手程序："
    echo "  $HELPER_SRC"
    echo "请重新运行 scripts/build-app.sh 构建完整的 WiFiSwitch.app，然后再试。"
    exit 1
fi

if [[ ! -f "$PLIST_SRC" ]]; then
    echo "错误：找不到 LaunchDaemon 配置文件："
    echo "  $PLIST_SRC"
    echo "请重新构建 WiFiSwitch.app，然后再试。"
    exit 1
fi

if ! /usr/bin/plutil -lint "$PLIST_SRC" >/dev/null; then
    echo "错误：LaunchDaemon 配置文件格式不正确：$PLIST_SRC"
    exit 1
fi

echo "正在安装 WiFiSwitch 后台助手…"

# 停掉旧版本（如果已经安装）。bootout 失败通常表示尚未加载，因此忽略即可。
/bin/launchctl bootout "system/$LABEL" >/dev/null 2>&1 || true

/usr/bin/install -d -o root -g wheel -m 755 "/Library/PrivilegedHelperTools" "$SUPPORT_DIR"
/usr/bin/install -o root -g wheel -m 755 "$HELPER_SRC" "$HELPER_DST"
/usr/bin/install -o root -g wheel -m 644 "$PLIST_SRC" "$PLIST_DST"

# 从网上下载的应用可能带有隔离属性；对复制到系统目录的文件尽量清掉它。
/usr/bin/xattr -d com.apple.quarantine "$HELPER_DST" >/dev/null 2>&1 || true
/usr/bin/xattr -d com.apple.quarantine "$PLIST_DST" >/dev/null 2>&1 || true
/usr/bin/xattr -d com.apple.provenance "$HELPER_DST" >/dev/null 2>&1 || true
/usr/bin/xattr -d com.apple.provenance "$PLIST_DST" >/dev/null 2>&1 || true

/usr/bin/plutil -lint "$PLIST_DST" >/dev/null

# 如果存在旧规则文件，保证它仍归 root 所有且只有管理员可写。
if [[ -f "$SUPPORT_DIR/rules.json" ]]; then
    /usr/sbin/chown root:wheel "$SUPPORT_DIR/rules.json" 2>/dev/null || true
    /bin/chmod 644 "$SUPPORT_DIR/rules.json" 2>/dev/null || true
fi

/bin/launchctl enable "system/$LABEL" >/dev/null 2>&1 || true

if ! /bin/launchctl bootstrap system "$PLIST_DST"; then
    echo "launchctl bootstrap 未成功，改为尝试兼容的加载方式…"
    /bin/launchctl load -w "$PLIST_DST"
fi

# 给 launchd 一点时间创建进程和 Mach 服务。
/bin/sleep 1

if /bin/launchctl print "system/$LABEL" >/dev/null 2>&1; then
    echo
    echo "安装完成：WiFiSwitch 后台助手正在运行。"
    echo "请回到菜单栏的 WiFiSwitch 窗口，点击“刷新状态”或重新打开面板。"
    echo "助手日志：$LOG_PATH"
    echo "规则文件：$SUPPORT_DIR/rules.json"
else
    echo
    echo "助手程序和配置已复制到系统目录，但 launchd 未能启动它。"
    echo "请查看日志：$LOG_PATH"
    echo "也可在“终端”里运行以下命令检查状态："
    echo "  sudo launchctl print system/$LABEL"
    exit 1
fi
