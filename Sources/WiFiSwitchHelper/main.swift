import Foundation
import WiFiSwitchCore

let arguments = CommandLine.arguments
if arguments.contains("--version") {
    print("wifiswitch-helper \(WiFiSwitchInfo.version)")
    exit(0)
}

let store = RuleStore()
do {
    try store.load()
} catch {
    // Never let one corrupt file permanently disable the daemon. Preserve the original
    // bytes for inspection, then continue with no rules so the menu bar app can still
    // report status and let the user save fresh rules.
    let backupPath = store.fileURL.path + ".corrupt-\(Int(Date().timeIntervalSince1970))"
    try? FileManager.default.copyItem(at: store.fileURL, to: URL(fileURLWithPath: backupPath))
    helperLog("规则加载失败，已以空规则启动；原文件备份到 \(backupPath)。原因：\(error.localizedDescription)")
}

let baseController = NetworksetupWiFiController()
let controller = ReportedSSIDController(base: baseController)
let service = HelperService(controller: controller, store: store)
let runtime = HelperRuntime(service: service)
runtime.start()

// Keeps the process alive while the XPC listener, polling timer, and IOKit dispatch sources
// do their work. The helper exits through the signal handler registered in HelperRuntime.
dispatchMain()
