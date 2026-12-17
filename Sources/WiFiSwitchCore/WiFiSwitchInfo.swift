import Foundation

/// Constants shared by the menu bar app, the helper, and the packaging scripts.
public enum WiFiSwitchInfo {
    public static let version = "1.2.0"
    public static let helperLabel = "com.wifiswitch.helper"
    public static let helperMachServiceName = "com.wifiswitch.helper"
    public static let installedHelperPath = "/Library/PrivilegedHelperTools/com.wifiswitch.helper"
    public static let launchDaemonPath = "/Library/LaunchDaemons/com.wifiswitch.helper.plist"
    public static let supportDirectoryPath = "/Library/Application Support/WiFiSwitch"
    public static let rulesFilePath = supportDirectoryPath + "/rules.json"
}
