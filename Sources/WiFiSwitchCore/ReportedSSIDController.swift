import Foundation

/// Wraps a `WiFiControlling` source and lets the menu bar app supply the SSID it read after
/// receiving Location Services authorization.
///
/// Starting with macOS 14, CLI tools and daemons cannot read the SSID without that permission.
/// The app reports a fresh SSID every couple of seconds while it is running. Reports expire
/// after `maxAge`, after which the wrapper falls back to the base source so an app crash or
/// quit can never leave a stale SSID that applies the wrong rule.
public final class ReportedSSIDController: WiFiControlling, @unchecked Sendable {
    private let base: WiFiControlling
    private let maxAge: TimeInterval
    private let now: () -> Date
    private let lock = NSLock()
    private var reportedSSID: String?
    private var reportedAt: Date?

    public init(
        base: WiFiControlling,
        maxAge: TimeInterval = 20,
        now: @escaping () -> Date = Date.init
    ) {
        self.base = base
        self.maxAge = maxAge
        self.now = now
    }

    /// Pass nil (or an empty string) when the app cannot currently read an SSID.
    public func updateReportedSSID(_ ssid: String?) {
        lock.lock()
        defer { lock.unlock() }
        if let ssid, !ssid.isEmpty {
            reportedSSID = ssid
        } else {
            reportedSSID = nil
        }
        reportedAt = now()
    }

    public func currentSSID() throws -> String? {
        if let ssid = freshReportedSSID() {
            return ssid
        }
        return try base.currentSSID()
    }

    public func snapshot() throws -> WiFiSnapshot {
        var snapshot = try base.snapshot()
        if let ssid = freshReportedSSID() {
            snapshot.ssid = ssid
        }
        return snapshot
    }

    public func apply(_ rule: WiFiRule) throws {
        try base.apply(rule)
    }

    private func freshReportedSSID() -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let reportedSSID, let reportedAt else { return nil }
        let elapsed = now().timeIntervalSince(reportedAt)
        return elapsed >= 0 && elapsed <= maxAge ? reportedSSID : nil
    }
}
