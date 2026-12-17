import Foundation

public enum ApplyOutcome: Equatable, Sendable {
    case notDue
    case noSSID
    case noRule
    case ruleDisabled
    case unchanged
    case applied(LastApplication)
    case notConnected
    case failed(String)

    public var didApply: Bool {
        if case .applied = self { return true }
        return false
    }

    public var failureMessage: String? {
        if case .failed(let message) = self { return message }
        return nil
    }
}

/// Decides *when* a saved rule should run:
/// - on the first observation after the helper starts or wakes;
/// - whenever the associated SSID changes to a different network;
/// - when the user explicitly saves or enables a rule for the current network;
/// - after a previous attempt failed (retried on a cooldown).
///
/// Merely staying on the same SSID never reapplies a rule. If the live IPv4 configuration
/// already matches the rule, `networksetup` is not called at all.
public final class RuleEngine {
    public let controller: WiFiControlling
    public let store: RuleStore
    public let retryInterval: TimeInterval

    public private(set) var lastObservedSSID: String?
    public private(set) var hasObserved = false
    public private(set) var lastApplication: LastApplication?
    public private(set) var lastError: String?

    private var retrySSID: String?
    private var nextRetryAt: Date?

    public init(controller: WiFiControlling, store: RuleStore, retryInterval: TimeInterval = 10) {
        self.controller = controller
        self.store = store
        self.retryInterval = retryInterval
    }

    /// Forget the previous association, e.g. after the Mac wakes from sleep. The next tick
    /// treats the current SSID as newly observed and applies its rule if needed.
    public func resetObservation() {
        hasObserved = false
        lastObservedSSID = nil
        retrySSID = nil
        nextRetryAt = nil
    }

    /// Clear a previously surfaced application error (used when a rule is disabled/deleted).
    public func clearFailure() {
        lastError = nil
        retrySSID = nil
        nextRetryAt = nil
    }

    @discardableResult
    public func tick(now: Date = Date()) -> ApplyOutcome {
        let ssid: String?
        do {
            ssid = try controller.currentSSID()
        } catch {
            let message = "读取当前 Wi‑Fi 失败：\(error.localizedDescription)"
            lastError = message
            if hasObserved, let pendingSSID = lastObservedSSID, nextRetryAt == nil {
                retrySSID = pendingSSID
                nextRetryAt = now.addingTimeInterval(retryInterval)
            }
            return .failed(message)
        }

        if hasObserved && ssid == lastObservedSSID {
            if let ssid, retrySSID == ssid, let nextRetryAt, now >= nextRetryAt {
                return applyForCurrentSSID(ssid, now: now)
            }
            return .notDue
        }

        hasObserved = true
        lastObservedSSID = ssid
        retrySSID = nil
        nextRetryAt = nil
        lastError = nil

        guard let ssid else { return .noSSID }
        return applyForCurrentSSID(ssid, now: now)
    }

    /// Applies the rule for the currently connected network, independent of SSID-change
    /// detection. Used when the user explicitly saves or re-enables a rule. Caller should
    /// first verify the Mac is connected to `ssid`.
    @discardableResult
    public func applyCurrentRule(for ssid: String, now: Date = Date()) -> ApplyOutcome {
        applyForCurrentSSID(ssid, now: now)
    }

    private func applyForCurrentSSID(_ ssid: String, now: Date) -> ApplyOutcome {
        guard var rule = store.rule(for: ssid) else {
            retrySSID = nil
            nextRetryAt = nil
            return .noRule
        }
        guard rule.isEnabled, rule.isValid else { return .ruleDisabled }

        let snapshot: WiFiSnapshot
        do {
            snapshot = try controller.snapshot()
        } catch {
            let message = "检查当前网络配置失败：\(error.localizedDescription)"
            scheduleRetry(for: ssid, now: now, message: message)
            return .failed(message)
        }
        guard snapshot.ssid == ssid else { return .notConnected }

        hasObserved = true
        lastObservedSSID = ssid

        // Rules saved before DNS/search-domain capture (or manually prepared rules left
        // blank) are completed from the live DHCP configuration before the first apply.
        // This repairs the missing-DNS bug without requiring the user to re-save the rule.
        rule = enrichMissingNetworkSettingsIfNeeded(in: rule, from: snapshot)

        if snapshot.config?.matches(
            rule,
            dnsServers: snapshot.dnsServers,
            searchDomains: snapshot.searchDomains
        ) == true {
            clearFailure()
            return .unchanged
        }

        do {
            try controller.apply(rule)
        } catch {
            let message = "自动切换为「\(rule.mode.title)」失败：\(error.localizedDescription)"
            scheduleRetry(for: ssid, now: now, message: message)
            return .failed(message)
        }

        let detail: String
        switch rule.mode {
        case .dhcp:
            detail = "已切换为自动获取 IP（DHCP）"
        case .staticIPv4:
            detail = "已固定为 \(rule.staticConfig?.ipAddress ?? "保存的 IP")"
        }
        let record = LastApplication(ssid: ssid, mode: rule.mode, appliedAt: now, detail: detail)
        lastApplication = record
        clearFailure()
        return .applied(record)
    }

    private func enrichMissingNetworkSettingsIfNeeded(
        in rule: WiFiRule,
        from snapshot: WiFiSnapshot
    ) -> WiFiRule {
        guard rule.mode == .staticIPv4, var config = rule.staticConfig else { return rule }
        var changed = false
        if config.dnsServers == nil, !snapshot.dnsServers.isEmpty {
            config.dnsServers = snapshot.dnsServers
            changed = true
        }
        if config.searchDomains == nil, !snapshot.searchDomains.isEmpty {
            config.searchDomains = snapshot.searchDomains
            changed = true
        }
        guard changed else { return rule }

        let upgraded = WiFiRule(
            ssid: rule.ssid,
            mode: .staticIPv4,
            staticConfig: config,
            isEnabled: rule.isEnabled,
            updatedAt: rule.updatedAt
        )
        // Best effort persistence. Even if the write fails, applying the enriched rule
        // fixes DNS for this connection; the next successful save/tick can try again.
        _ = try? store.upsert(upgraded)
        return upgraded
    }

    private func scheduleRetry(for ssid: String, now: Date, message: String) {
        lastError = message
        retrySSID = ssid
        nextRetryAt = now.addingTimeInterval(retryInterval)
    }
}
