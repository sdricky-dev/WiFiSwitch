#!/bin/bash
# WiFiSwitch 后台助手卸载脚本。
# 用法：在应用内点击“卸载后台助手”，或在“终端”运行：
#   sudo bash "/path/to/WiFiSwitch.app/Contents/Resources/uninstall-helper.command" [--purge-rules]

set -euo pipefail

LABEL="com.wifiswitch.helper"
HELPER_DST="/Library/PrivilegedHelperTools/com.wifiswitch.helper"
PLIST_DST="/Library/LaunchDaemons/com.wifiswitch.helper.plist"
SUPPORT_DIR="/Library/Application Support/WiFiSwitch"
RULES_PATH="$SUPPORT_DIR/rules.json"

pause_on_exit() {
    local code=$?
    if [[ -t 0 && "${WIFISWITCH_NO_PAUSE:-0}" != "1" ]]; then
        echo
        read -r -p "按回车键关闭此窗口…" _ || true
    fi
    exit "$code"
}

PURGE_RULES=0
for argument in "$@"; do
    case "$argument" in
        --purge-rules)
            PURGE_RULES=1
            ;;
        *)
            echo "未知参数：$argument"
            echo "用法：uninstall-helper.command [--purge-rules]"
            exit 2
            ;;
    esac
done

if [[ $EUID -ne 0 ]]; then
    echo "卸载 WiFiSwitch 后台助手需要管理员权限。"
    echo "接下来会要求输入你的 Mac 登录密码（输入时不会显示字符）。"
    echo
    exec /usr/bin/sudo /bin/bash "$0" "$@"
fi

trap pause_on_exit EXIT

echo "正在卸载 WiFiSwitch 后台助手…"

# 从 launchd 卸载，并确保启动项被禁用。
/bin/launchctl bootout "system/$LABEL" >/dev/null 2>&1 || true
/bin/launchctl unload -w "$PLIST_DST" >/dev/null 2>&1 || true

/bin/rm -f -- "$PLIST_DST"
/bin/rm -f -- "$HELPER_DST"

/bin/sleep 1

if /bin/launchctl print "system/$LABEL" >/dev/null 2>&1; then
    echo "后台助手仍在运行。请重启 Mac 后再次运行本脚本，或在“活动监视器”中结束 com.wifiswitch.helper。"
    exit 1
fi

if [[ $PURGE_RULES -eq 1 ]]; then
    /bin/rm -f -- "$RULES_PATH"
    /bin/rmdir -- "$SUPPORT_DIR" >/dev/null 2>&1 || true
fi

echo
echo "卸载完成：WiFiSwitch 后台助手已停止并从系统中移除。"
if [[ $PURGE_RULES -eq 0 && -f "$RULES_PATH" ]]; then
    echo "你保存的规则仍保留在：$RULES_PATH"
    echo "如果以后重新安装助手，这些规则会继续生效。"
    echo "如需同时清空规则，可运行：sudo bash \"$0\" --purge-rules"
fi
echo "当前 Wi‑Fi 的 IPv4 设置不会被此脚本改动。"
echo "请回到 WiFiSwitch 窗口点击“刷新状态”；不再需要本应用时，可把它移到废纸篓。"
