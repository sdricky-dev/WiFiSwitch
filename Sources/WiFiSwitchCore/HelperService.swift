import Foundation

/// All rule mutations and automatic application live here, inside the privileged helper.
/// The menu bar app is only a client and never changes network settings directly.
///
/// Call every method from a single serial queue. The helper executable uses one utility
/// queue for both XPC requests and its timer; it does not call these methods concurrently.
public final class HelperService {
    public let controller: WiFiControlling
    public let store: RuleStore
    public let engine: RuleEngine
    public let version: String
    public let retryInterval: TimeInterval

    public init(
        controller: WiFiControlling,
        store: RuleStore,
        version: String = WiFiSwitchInfo.version,
        retryInterval: TimeInterval = 10
    ) {
        self.controller = controller
        self.store = store
        self.engine = RuleEngine(controller: controller, store: store, retryInterval: retryInterval)
        self.version = version
        self.retryInterval = retryInterval
    }

    // MARK: - Automatic application

    @discardableResult
    public func tick(now: Date = Date()) -> ApplyOutcome {
        engine.tick(now: now)
    }

    public func resetObservation() {
        engine.resetObservation()
    }

    // MARK: - Status

    public func status() -> HelperStatus {
        var snapshot: WiFiSnapshot?
        var snapshotError: String?
        do {
            snapshot = try controller.snapshot()
        } catch {
            snapshotError = "无法读取当前 Wi‑Fi 状态：\(error.localizedDescription)"
        }
        return HelperStatus(
            version: version,
            snapshot: snapshot,
            snapshotError: snapshotError,
            rules: store.rules,
            lastApplication: engine.lastApplication,
            // A live snapshot failure already carries the useful message; avoid duplicating it.
            lastError: snapshotError == nil ? engine.lastError : nil
        )
    }

    // MARK: - Requests

    public func handle(_ request: HelperRequest, now: Date = Date()) -> HelperResponse {
        switch request.action {
        case .status:
            return HelperResponse(ok: true, status: status())
        case .saveCurrent:
            return handleSaveCurrent(request, now: now)
        case .saveManual:
            return handleSaveManual(request, now: now)
        case .setEnabled:
            return handleSetEnabled(request, now: now)
        case .delete:
            return handleDelete(request)
        case .reportSSID:
            return handleReportSSID(request, now: now)
        }
    }

    private func handleSaveCurrent(_ request: HelperRequest, now: Date) -> HelperResponse {
        guard let ssid = request.ssid, let mode = request.mode else {
            return failure("保存请求缺少 Wi‑Fi 名称或 IP 模式。")
        }
        guard RuleValidator.isValidSSID(ssid) else {
            return failure("当前 Wi‑Fi 名称无法记录：名称需为 1–32 字节，且不能包含控制字符。")
        }

        let snapshot: WiFiSnapshot
        do {
            snapshot = try controller.snapshot()
        } catch {
            return failure("无法读取当前 Wi‑Fi 状态：\(error.localizedDescription)")
        }
        guard snapshot.ssid == ssid else {
            return failure("请先连接到「\(ssid)」后再保存它的规则。当前连接的 Wi‑Fi 可能已改变。")
        }

        var staticConfig: StaticIPv4Config?
        if mode == .staticIPv4 {
            guard let config = snapshot.config,
                  let ip = config.ipAddress,
                  let mask = config.subnetMask,
                  let router = config.router,
                  StaticIPv4Config(ipAddress: ip, subnetMask: mask, router: router).isValid else {
                return failure("当前连接还没有取得完整、有效的 IPv4 地址、子网掩码和路由器。请稍候重试。")
            }
            var captured = StaticIPv4Config(ipAddress: ip, subnetMask: mask, router: router)
            // DNS/search domains are part of the working DHCP configuration. Without them
            // `networksetup -setmanual` can leave macOS with no resolver at all.
            if !snapshot.dnsServers.isEmpty { captured.dnsServers = snapshot.dnsServers }
            if !snapshot.searchDomains.isEmpty { captured.searchDomains = snapshot.searchDomains }
            staticConfig = captured
        }

        let rule = WiFiRule(
            ssid: ssid,
            mode: mode,
            staticConfig: staticConfig,
            isEnabled: true,
            updatedAt: now
        )
        do {
            try store.upsert(rule)
        } catch {
            return failure("无法保存规则：\(error.localizedDescription)")
        }

        let outcome = engine.applyCurrentRule(for: ssid, now: now)
        let current = status()
        switch outcome {
        case .applied(let record):
            return HelperResponse(ok: true, message: "已保存并立即应用：\(record.detail)。", status: current)
        case .unchanged:
            return HelperResponse(ok: true, message: "已保存；当前网络已经是所选配置，无需重复设置。", status: current)
        case .failed(let message):
            return HelperResponse(
                ok: false, message: "规则已保存，但未能立即应用。", error: message, status: current
            )
        case .notConnected:
            return HelperResponse(ok: true, message: "规则已保存，将在连接到该 Wi‑Fi 时自动应用。", status: current)
        case .notDue, .noSSID, .noRule, .ruleDisabled:
            return HelperResponse(ok: true, message: "规则已保存。", status: current)
        }
    }

    /// Saves a rule that was entered manually in the app. Unlike `saveCurrent`, this does not
    /// require the Mac to be connected to the network yet, so rules can be prepared in advance.
    private func handleSaveManual(_ request: HelperRequest, now: Date) -> HelperResponse {
        guard let ssid = request.ssid, let mode = request.mode else {
            return failure("保存请求缺少 Wi‑Fi 名称或 IP 模式。")
        }
        guard RuleValidator.isValidSSID(ssid) else {
            return failure("Wi‑Fi 名称无效：需为 1–32 字节，且不能包含控制字符。")
        }
        guard store.rule(for: ssid) == nil else {
            return failure("已存在「\(ssid)」的规则。请连接该 Wi‑Fi 后修改，或先删除原规则。")
        }

        let staticConfig = mode == .staticIPv4 ? request.staticConfig : nil
        let rule = WiFiRule(ssid: ssid, mode: mode, staticConfig: staticConfig, isEnabled: true, updatedAt: now)
        do {
            try RuleValidator.validate(rule)
        } catch {
            return failure("保存失败：\(error.localizedDescription)")
        }
        do {
            try store.upsert(rule)
        } catch {
            return failure("无法保存规则：\(error.localizedDescription)")
        }

        let outcome = engine.applyCurrentRule(for: ssid, now: now)
        let current = status()
        switch outcome {
        case .applied(let record):
            return HelperResponse(ok: true, message: "已保存并立即应用：\(record.detail)。", status: current)
        case .unchanged:
            return HelperResponse(ok: true, message: "已保存；当前网络已经是所选配置，无需重复设置。", status: current)
        case .failed(let message):
            return HelperResponse(
                ok: false, message: "规则已保存，但未能立即应用。", error: message, status: current
            )
        case .notConnected:
            return HelperResponse(ok: true, message: "规则已保存，将在连接到该 Wi‑Fi 时自动应用。", status: current)
        case .notDue, .noSSID, .noRule, .ruleDisabled:
            return HelperResponse(ok: true, message: "规则已保存。", status: current)
        }
    }

    /// Receives the SSID the app read after Location Services authorization. The wrapper keeps
    /// it only briefly; the app sends a fresh report every poll while it is running.
    private func handleReportSSID(_ request: HelperRequest, now: Date) -> HelperResponse {
        guard let reportingController = controller as? ReportedSSIDController else {
            return failure("当前后台助手不支持接收 Wi‑Fi 名称，请重新安装后台助手。")
        }
        let raw = request.ssid ?? ""
        let ssid: String? = raw.isEmpty ? nil : (RuleValidator.isValidSSID(raw) ? raw : nil)
        reportingController.updateReportedSSID(ssid)
        _ = engine.tick(now: now)
        return HelperResponse(ok: true, status: status())
    }

    private func handleSetEnabled(_ request: HelperRequest, now: Date) -> HelperResponse {
        guard let ssid = request.ssid, let enabled = request.enabled else {
            return failure("启用或停用请求缺少必要参数。")
        }
        guard let existing = store.rule(for: ssid) else {
            return failure("未找到「\(ssid)」的规则。")
        }
        guard existing.isEnabled != enabled else {
            return HelperResponse(
                ok: true,
                message: enabled ? "规则已经是启用状态。" : "规则已经是停用状态。",
                status: status()
            )
        }

        do {
            try store.setEnabled(enabled, for: ssid, now: now)
        } catch {
            return failure("无法更新规则：\(error.localizedDescription)")
        }

        if !enabled {
            engine.clearFailure()
            let current = status()
            return HelperResponse(ok: true, message: "已停用「\(ssid)」的规则；当前网络设置不会改变。", status: current)
        }

        let outcome = engine.applyCurrentRule(for: ssid, now: now)
        let current = status()
        switch outcome {
        case .applied(let record):
            return HelperResponse(ok: true, message: "已启用并立即应用：\(record.detail)。", status: current)
        case .unchanged:
            return HelperResponse(ok: true, message: "已启用；当前网络已经是所选配置。", status: current)
        case .notConnected:
            return HelperResponse(ok: true, message: "已启用，将在连接到该 Wi‑Fi 时自动应用。", status: current)
        case .failed(let message):
            return HelperResponse(
                ok: false, message: "规则已启用，但未能立即应用。", error: message, status: current
            )
        case .notDue, .noSSID, .noRule, .ruleDisabled:
            return HelperResponse(ok: true, message: "规则已启用。", status: current)
        }
    }

    private func handleDelete(_ request: HelperRequest) -> HelperResponse {
        guard let ssid = request.ssid else {
            return failure("删除请求缺少 Wi‑Fi 名称。")
        }
        do {
            let removed = try store.remove(ssid: ssid)
            guard removed else { return failure("未找到「\(ssid)」的规则。") }
        } catch {
            return failure("无法删除规则：\(error.localizedDescription)")
        }
        engine.clearFailure()
        return HelperResponse(
            ok: true,
            message: "已删除「\(ssid)」的规则；当前网络设置保持不变。",
            status: status()
        )
    }

    private func failure(_ message: String) -> HelperResponse {
        HelperResponse(ok: false, error: message, status: status())
    }
}
