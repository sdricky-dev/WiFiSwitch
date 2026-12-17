import AppKit
import Combine
import CoreLocation
import CoreWLAN
import Foundation
import WiFiSwitchCore

enum AppPhase: Equatable {
    case checking
    case notInstalled
    case connected
    case unreachable(String)
}

enum ToastKind: Equatable {
    case success
    case error
    case info
}

struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    let kind: ToastKind
    let text: String
}

enum InstallerKind {
    case install
    case uninstall
}

struct SaveRuleContext: Identifiable {
    let id = UUID()
    let snapshot: WiFiSnapshot
    let existingRule: WiFiRule?

    init(snapshot: WiFiSnapshot, existingRule: WiFiRule?) {
        self.snapshot = snapshot
        self.existingRule = existingRule
    }
}

struct ManualRuleContext: Identifiable {
    let id = UUID()
    let suggestedSSID: String
    let suggestedStaticConfig: StaticIPv4Config?

    init(suggestedSSID: String = "", suggestedStaticConfig: StaticIPv4Config? = nil) {
        self.suggestedSSID = suggestedSSID
        self.suggestedStaticConfig = suggestedStaticConfig
    }
}

@MainActor
final class AppModel: NSObject, ObservableObject {
    @Published private(set) var phase: AppPhase = .checking
    @Published private(set) var status: HelperStatus?
    @Published private(set) var connectionError: String?
    @Published private(set) var isRefreshing = false
    @Published private(set) var isBusy = false
    @Published private(set) var toast: ToastMessage?
    @Published private(set) var locationAuthorizationStatus: CLAuthorizationStatus = .notDetermined
    @Published var saveSheet: SaveRuleContext?
    @Published var manualRuleSheet: ManualRuleContext?
    @Published var pendingDeletion: WiFiRule?

    private let client = HelperXPCClient()
    private let locationManager = CLLocationManager()
    private var pollingTask: Task<Void, Never>?
    private var toastDismissTask: Task<Void, Never>?

    override init() {
        super.init()
        locationAuthorizationStatus = locationManager.authorizationStatus
    }

    // MARK: Derived state

    var currentSnapshot: WiFiSnapshot? { status?.snapshot }
    var currentSSID: String? { status?.snapshot?.ssid }

    func rule(for ssid: String) -> WiFiRule? {
        status?.rules.first(where: { $0.ssid == ssid })
    }

    var isConnectedToHelper: Bool {
        if case .connected = phase { return true }
        return false
    }

    var isLocationAuthorized: Bool {
        // macOS always reports the "when in use" request as authorizedAlways.
        locationAuthorizationStatus == .authorizedAlways
    }

    var locationServicesEnabled: Bool {
        CLLocationManager.locationServicesEnabled()
    }

    var helperFilesPresent: Bool {
        let fm = FileManager.default
        return fm.isExecutableFile(atPath: WiFiSwitchInfo.installedHelperPath)
            && fm.fileExists(atPath: WiFiSwitchInfo.launchDaemonPath)
    }

    // MARK: Polling

    func startPolling() {
        guard pollingTask == nil else { return }
        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                do {
                    try await Task.sleep(nanoseconds: 2_000_000_000)
                } catch {
                    return
                }
            }
        }
    }

    func stopPolling() {
        pollingTask?.cancel()
        pollingTask = nil
    }

    func refreshInBackground() {
        Task { [weak self] in
            await self?.refresh()
        }
    }

    func refreshNow() {
        Task { [weak self] in
            await self?.refresh(manual: true)
        }
    }

    func refresh(manual: Bool = false) async {
        if isBusy {
            if manual { showToast("正在处理另一个操作，请稍候。", kind: .info) }
            return
        }
        guard !isRefreshing else {
            if manual { showToast("正在刷新，请稍候。", kind: .info) }
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }
        locationAuthorizationStatus = locationManager.authorizationStatus

#if DEBUG
        // 仅调试构建：WIFISWITCH_UI_PREVIEW=1 时展示一组只读示例数据，方便在没有安装
        // 特权助手的开发机上检查 Dashboard / 规则列表 / 保存面板的布局。
        if PreviewFixtures.isEnabled {
            if PreviewFixtures.scenario == "onboarding" {
                status = nil
                connectionError = nil
                phase = .notInstalled
                return
            }
            status = PreviewFixtures.status()
            connectionError = nil
            phase = .connected
            locationAuthorizationStatus = PreviewFixtures.locationAuthorizationStatus
            return
        }
#endif

        guard helperFilesPresent else {
            status = nil
            connectionError = nil
            phase = .notInstalled
            if manual { showToast("尚未检测到后台助手，请先安装。", kind: .info) }
            return
        }

        do {
            let response = try await client.send(HelperRequest(action: .status))
            guard response.ok, var newStatus = response.status else {
                let message = response.error ?? response.message ?? "后台助手返回了无法识别的状态。"
                status = nil
                connectionError = message
                phase = .unreachable(message)
                if manual { showToast(message, kind: .error) }
                return
            }

            guard newStatus.version == WiFiSwitchInfo.version else {
                let message = "后台助手版本过旧（已安装 \(newStatus.version)，应用需要 \(WiFiSwitchInfo.version)）。请重新安装后台助手，已保存的规则会保留。"
                status = nil
                connectionError = message
                phase = .unreachable(message)
                if manual { showToast(message, kind: .error) }
                return
            }

            // macOS hides the SSID from CLI tools unless the calling app has Location Services
            // permission. Read it here (where that permission is granted) and report it to the
            // helper with every poll; the helper lets the report expire if this app quits.
            let reportedSSID = readCurrentSSID(interfaceName: newStatus.snapshot?.interfaceName)
            let reportResponse = try await client.send(
                HelperRequest(action: .reportSSID, ssid: reportedSSID)
            )
            guard reportResponse.ok, let reportedStatus = reportResponse.status else {
                let message = reportResponse.error ?? reportResponse.message ?? "后台助手无法接收 Wi‑Fi 名称。"
                status = nil
                connectionError = message
                phase = .unreachable(message)
                if manual { showToast(message, kind: .error) }
                return
            }
            newStatus = reportedStatus

            status = newStatus
            connectionError = nil
            phase = .connected
        } catch {
            let message = Self.describe(error)
            status = nil
            connectionError = message
            phase = .unreachable(message)
            if manual { showToast(message, kind: .error) }
        }
    }

    // MARK: Actions

    /// Common XPC action path. Returns nil on success, or a user-facing error on failure.
    @discardableResult
    private func sendAction(_ request: HelperRequest) async -> String? {
        guard !isBusy else { return "另一个操作正在进行，请稍候。" }
#if DEBUG
        if PreviewFixtures.isEnabled {
            let message = "当前是界面预览模式，不会执行任何系统操作。"
            showToast(message, kind: .info)
            return message
        }
#endif
        isBusy = true
        defer { isBusy = false }

        do {
            let response = try await client.send(request, timeout: 12)
            if let newStatus = response.status {
                status = newStatus
                connectionError = nil
                phase = .connected
            }
            if response.ok {
                showToast(response.message ?? "操作成功。", kind: .success)
                return nil
            }
            let parts = [response.message, response.error].compactMap { $0 }.filter { !$0.isEmpty }
            let detail = parts.isEmpty ? "操作没有成功，后台助手未提供更多信息。" : parts.joined(separator: "\n")
            showToast(detail, kind: .error)
            return detail
        } catch {
            let message = Self.describe(error)
            status = nil
            connectionError = message
            phase = helperFilesPresent ? .unreachable(message) : .notInstalled
            saveSheet = nil
            manualRuleSheet = nil
            showToast(message, kind: .error)
            return message
        }
    }

    @discardableResult
    func saveRule(ssid: String, mode: RuleMode) async -> String? {
        await sendAction(HelperRequest(action: .saveCurrent, ssid: ssid, mode: mode))
    }

    @discardableResult
    func saveManualRule(ssid: String, mode: RuleMode, staticConfig: StaticIPv4Config?) async -> String? {
        await sendAction(HelperRequest(action: .saveManual, ssid: ssid, mode: mode, staticConfig: staticConfig))
    }

    func setEnabled(ssid: String, enabled: Bool) async {
        await sendAction(HelperRequest(action: .setEnabled, ssid: ssid, enabled: enabled))
    }

    func deleteRule(ssid: String) async {
        await sendAction(HelperRequest(action: .delete, ssid: ssid))
    }

    // MARK: In-popover overlays

    func presentSaveSheet() {
        guard isConnectedToHelper, let snapshot = status?.snapshot else {
            showToast("尚未读取到当前网络，请稍候重试。", kind: .info)
            return
        }
        guard let ssid = snapshot.ssid else {
            showToast("请先连接到一个 Wi‑Fi 后再创建规则。", kind: .info)
            return
        }
        guard !isBusy else {
            showToast("正在处理另一个操作，请稍候。", kind: .info)
            return
        }
        saveSheet = SaveRuleContext(snapshot: snapshot, existingRule: rule(for: ssid))
    }

    func presentEdit(for rule: WiFiRule) {
        guard !isBusy else {
            showToast("正在处理另一个操作，请稍候。", kind: .info)
            return
        }
        guard let snapshot = status?.snapshot, snapshot.ssid == rule.ssid else {
            showToast("请先连接到「\(rule.ssid)」，再修改它的规则。", kind: .info)
            return
        }
        saveSheet = SaveRuleContext(snapshot: snapshot, existingRule: rule)
    }

    func cancelSaveSheet() {
        guard !isBusy else { return }
        saveSheet = nil
    }

    func presentManualRuleSheet() {
        guard isConnectedToHelper else {
            showToast("后台助手尚未连接，请稍候重试。", kind: .info)
            return
        }
        guard !isBusy else {
            showToast("正在处理另一个操作，请稍候。", kind: .info)
            return
        }

        let snapshot = status?.snapshot
        var suggested: StaticIPv4Config?
        if let config = snapshot?.config, config.isValidForStaticBinding,
           let ip = config.ipAddress, let mask = config.subnetMask, let router = config.router {
            suggested = StaticIPv4Config(ipAddress: ip, subnetMask: mask, router: router)
        }
        manualRuleSheet = ManualRuleContext(
            suggestedSSID: snapshot?.ssid ?? "",
            suggestedStaticConfig: suggested
        )
    }

    func cancelManualRuleSheet() {
        guard !isBusy else { return }
        manualRuleSheet = nil
    }

    func requestDeletion(_ rule: WiFiRule) {
        guard !isBusy else {
            showToast("正在处理另一个操作，请稍候。", kind: .info)
            return
        }
        pendingDeletion = rule
    }

    func cancelDeletion() {
        pendingDeletion = nil
    }

    func confirmDeletion() {
        guard !isBusy, let rule = pendingDeletion else { return }
        pendingDeletion = nil
        Task { [weak self] in
            await self?.deleteRule(ssid: rule.ssid)
        }
    }

    // MARK: Helper installer

    func openInstaller(_ kind: InstallerKind) {
        let base = kind == .install ? "install-helper" : "uninstall-helper"
        guard let url = Bundle.main.url(forResource: base, withExtension: "command") else {
            showToast("应用资源中缺少 \(base).command，请重新构建 WiFiSwitch.app。", kind: .error)
            return
        }
        let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open([url], withApplicationAt: terminal, configuration: configuration) { [weak self] _, error in
            guard let error else { return }
            Task { @MainActor [weak self] in
                self?.showToast("无法打开终端：\(error.localizedDescription)", kind: .error)
            }
        }
    }

    // MARK: Location access (needed to read the current Wi-Fi name)

    func requestLocationAccess() {
#if DEBUG
        if PreviewFixtures.isEnabled {
            showToast("当前是界面预览模式，不会请求定位权限。", kind: .info)
            return
        }
#endif
        guard locationServicesEnabled else {
            openLocationSettings()
            return
        }
        locationAuthorizationStatus = locationManager.authorizationStatus
        switch locationAuthorizationStatus {
        case .notDetermined:
            NSApp.activate(ignoringOtherApps: true)
            locationManager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            openLocationSettings()
        case .authorizedAlways:
            refreshInBackground()
        @unknown default:
            openLocationSettings()
        }
    }

    func openLocationSettings() {
#if DEBUG
        if PreviewFixtures.isEnabled {
            showToast("当前是界面预览模式，不会打开系统设置。", kind: .info)
            return
        }
#endif
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") else { return }
        NSWorkspace.shared.open(url)
    }

    private func readCurrentSSID(interfaceName: String?) -> String? {
        guard isLocationAuthorized else { return nil }
        let wifiClient = CWWiFiClient.shared()
        let interface = interfaceName.flatMap { wifiClient.interface(withName: $0) } ?? wifiClient.interface()
        guard let ssid = interface?.ssid(), !ssid.isEmpty else { return nil }
        return ssid
    }

    // MARK: Toast

    func showToast(_ text: String, kind: ToastKind) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let newToast = ToastMessage(kind: kind, text: trimmed)
        toastDismissTask?.cancel()
        toast = newToast
        toastDismissTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: 4_500_000_000)
            } catch {
                return
            }
            guard let self, self.toast?.id == newToast.id else { return }
            self.toast = nil
        }
    }

    func dismissToast() {
        toastDismissTask?.cancel()
        toast = nil
    }

    private static func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription, !description.isEmpty {
            return description
        }
        return error.localizedDescription
    }
}

#if DEBUG
/// 只在 `-DDEBUG` 构建中存在；release 构建不包含这些示例数据，也不会进入预览分支。
enum PreviewFixtures {
    static var scenario: String {
        ProcessInfo.processInfo.environment["WIFISWITCH_UI_PREVIEW"] ?? ""
    }

    static var isEnabled: Bool {
        !scenario.isEmpty && scenario != "0"
    }

    static var locationAuthorizationStatus: CLAuthorizationStatus {
        scenario == "permission" || scenario == "disconnected" ? .notDetermined : .authorizedAlways
    }

    static func status() -> HelperStatus {
        let now = Date()
        if scenario == "permission" {
            return HelperStatus(
                version: WiFiSwitchInfo.version,
                snapshot: WiFiSnapshot(
                    ssid: nil,
                    interfaceName: "en0",
                    serviceName: "Wi‑Fi",
                    config: IPv4Config(
                        mode: .dhcp,
                        ipAddress: "192.168.50.40",
                        subnetMask: "255.255.255.0",
                        router: "192.168.50.1"
                    ),
                    dnsServers: ["114.114.114.114"],
                    searchDomains: ["lan"]
                ),
                rules: []
            )
        }
        if scenario == "disconnected" {
            return HelperStatus(
                version: WiFiSwitchInfo.version,
                snapshot: WiFiSnapshot(
                    ssid: nil,
                    interfaceName: "en0",
                    serviceName: "Wi‑Fi",
                    config: IPv4Config(mode: .unknown)
                ),
                rules: []
            )
        }

        let home = WiFiRule(
            ssid: "HomeNet-5G",
            mode: .dhcp,
            isEnabled: true,
            updatedAt: now.addingTimeInterval(-86_400 * 2)
        )
        let studio = WiFiRule(
            ssid: "Studio-Printer",
            mode: .staticIPv4,
            staticConfig: StaticIPv4Config(
                ipAddress: "192.168.50.88",
                subnetMask: "255.255.255.0",
                router: "192.168.50.1",
                dnsServers: ["114.114.114.114"],
                searchDomains: ["lan"]
            ),
            isEnabled: true,
            updatedAt: now.addingTimeInterval(-3_600 * 5)
        )
        let cafe = WiFiRule(
            ssid: "Cafe_Free_WiFi",
            mode: .dhcp,
            isEnabled: false,
            updatedAt: now.addingTimeInterval(-86_400 * 30)
        )
        let snapshot = WiFiSnapshot(
            ssid: "HomeNet-5G",
            interfaceName: "en0",
            serviceName: "Wi‑Fi",
            config: IPv4Config(
                mode: .dhcp,
                ipAddress: "192.168.50.105",
                subnetMask: "255.255.255.0",
                router: "192.168.50.1"
            ),
            dnsServers: ["114.114.114.114"],
            searchDomains: ["lan"]
        )
        let last = LastApplication(
            ssid: "HomeNet-5G",
            mode: .dhcp,
            appliedAt: now.addingTimeInterval(-180),
            detail: "已切换为 DHCP 并续租地址"
        )
        return HelperStatus(
            version: WiFiSwitchInfo.version,
            snapshot: snapshot,
            rules: [home, studio, cafe],
            lastApplication: last
        )
    }
}
#endif
