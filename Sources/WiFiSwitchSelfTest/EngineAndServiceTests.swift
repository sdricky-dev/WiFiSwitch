import Foundation
import WiFiSwitchCore

private enum StubError: LocalizedError {
    case failure(String)
    var errorDescription: String? {
        switch self {
        case .failure(let message): return message
        }
    }
}

private enum Fixtures {
    static let dhcp = IPv4Config(
        mode: .dhcp, ipAddress: "192.168.4.185", subnetMask: "255.255.252.0", router: "192.168.4.1"
    )
    static let dns = ["114.114.114.114"]
    static let searchDomains = ["lan"]
    static let staticA = StaticIPv4Config(ipAddress: "192.168.4.185", subnetMask: "255.255.252.0", router: "192.168.4.1")
    static let staticB = StaticIPv4Config(ipAddress: "10.20.30.40", subnetMask: "255.255.255.0", router: "10.20.30.1")
    static let staticWithDNS = StaticIPv4Config(
        ipAddress: "192.168.4.185", subnetMask: "255.255.252.0", router: "192.168.4.1",
        dnsServers: dns, searchDomains: searchDomains
    )
    static func manual(_ value: StaticIPv4Config) -> IPv4Config {
        IPv4Config(mode: .manual, ipAddress: value.ipAddress, subnetMask: value.subnetMask, router: value.router)
    }
}

private final class StubWiFiController: WiFiControlling {
    var ssid: String?
    var config: IPv4Config?
    var dnsServers: [String] = []
    var searchDomains: [String] = []
    var applyError: String?
    var snapshotError: String?
    var ssidReadError: String?
    var applyCalls: [WiFiRule] = []
    var snapshotCalls = 0
    var ssidCalls = 0

    func currentSSID() throws -> String? {
        ssidCalls += 1
        if let ssidReadError { throw StubError.failure(ssidReadError) }
        return ssid
    }

    func snapshot() throws -> WiFiSnapshot {
        snapshotCalls += 1
        if let snapshotError { throw StubError.failure(snapshotError) }
        return WiFiSnapshot(
            ssid: ssid, interfaceName: "en0", serviceName: "Wi-Fi",
            config: config ?? IPv4Config(mode: .unknown),
            dnsServers: dnsServers, searchDomains: searchDomains
        )
    }

    func apply(_ rule: WiFiRule) throws {
        if let applyError { throw StubError.failure(applyError) }
        applyCalls.append(rule)
        switch rule.mode {
        case .dhcp:
            config = Fixtures.dhcp
            dnsServers = []
            searchDomains = []
        case .staticIPv4:
            if let staticConfig = rule.staticConfig {
                config = Fixtures.manual(staticConfig)
                if let dns = staticConfig.dnsServers { dnsServers = dns }
                if let domains = staticConfig.searchDomains { searchDomains = domains }
            }
        }
    }
}

private final class EngineHarness {
    let controller: StubWiFiController
    let store: RuleStore
    let directory: URL
    let engine: RuleEngine
    let t0: Date

    init(store: RuleStore? = nil) {
        let controller = StubWiFiController()
        let made = makeTempStoreForEngine()
        let resolvedStore = store ?? made.0
        self.controller = controller
        self.directory = made.1
        self.store = resolvedStore
        self.engine = RuleEngine(controller: controller, store: resolvedStore, retryInterval: 10)
        self.t0 = Date(timeIntervalSince1970: 1_800_000_000)
    }

    deinit { try? FileManager.default.removeItem(at: directory) }
}

private func makeTempStoreForEngine() -> (RuleStore, URL) {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("WiFiSwitchEngineTests-\(UUID().uuidString)", isDirectory: true)
    let fileURL = directory.appendingPathComponent("rules.json")
    return (RuleStore(fileURL: fileURL), directory)
}

// MARK: - Engine timing and retry behavior

final class RuleEngineTests: SelfTestCase {
    func testAppliesOnFirstObservationAndOnSSIDTransitionsOnly() throws {
        let h = EngineHarness()
        try h.store.upsert(WiFiRule(ssid: "Home", mode: .dhcp, updatedAt: h.t0))
        try h.store.upsert(WiFiRule(ssid: "Office", mode: .staticIPv4,
                                     staticConfig: Fixtures.staticA, updatedAt: h.t0))
        try h.store.upsert(WiFiRule(ssid: "Lab", mode: .staticIPv4,
                                     staticConfig: Fixtures.staticB, updatedAt: h.t0))
        h.controller.ssid = "Home"
        h.controller.config = Fixtures.manual(Fixtures.staticA)

        let first = h.engine.tick(now: h.t0)
        guard case .applied(let record) = first else { return XCTFail("首次连接应触发应用：\(first)") }
        XCTAssertEqual(record.ssid, "Home")
        XCTAssertEqual(record.mode, .dhcp)
        XCTAssertEqual(h.controller.applyCalls.count, 1)
        XCTAssertEqual(h.controller.applyCalls.first?.ssid, "Home")
        XCTAssertEqual(h.engine.lastObservedSSID, "Home")
        XCTAssertTrue(h.engine.hasObserved)

        // Staying on the same SSID never reissues the command.
        XCTAssertEqual(h.engine.tick(now: h.t0 + 2), .notDue)
        XCTAssertEqual(h.engine.tick(now: h.t0 + 600), .notDue)
        XCTAssertEqual(h.controller.applyCalls.count, 1)

        // Switch to Office: its static rule is applied once.
        h.controller.ssid = "Office"
        h.controller.config = Fixtures.dhcp
        guard case .applied(let officeRecord) = h.engine.tick(now: h.t0 + 602) else {
            return XCTFail("切换到 Office 应触发固定 IP")
        }
        XCTAssertEqual(officeRecord.mode, .staticIPv4)
        XCTAssertEqual(h.controller.applyCalls.count, 2)
        XCTAssertEqual(h.controller.applyCalls.last?.staticConfig, Fixtures.staticA)
        XCTAssertEqual(h.controller.applyCalls.last?.mode, .staticIPv4)
        XCTAssertEqual(h.engine.tick(now: h.t0 + 604), .notDue)
        XCTAssertEqual(h.controller.applyCalls.count, 2)

        // Back to Home: DHCP is applied again.
        h.controller.ssid = "Home"
        h.controller.config = Fixtures.manual(Fixtures.staticA)
        guard case .applied = h.engine.tick(now: h.t0 + 606) else {
            return XCTFail("回到 Home 应再次应用 DHCP")
        }
        XCTAssertEqual(h.controller.applyCalls.last?.mode, .dhcp)
        XCTAssertEqual(h.controller.applyCalls.count, 3)

        // Lab has a different static configuration.
        h.controller.ssid = "Lab"
        h.controller.config = Fixtures.manual(Fixtures.staticA)
        guard case .applied = h.engine.tick(now: h.t0 + 608) else {
            return XCTFail("Lab 应应用自己的固定 IP")
        }
        XCTAssertEqual(h.controller.applyCalls.last?.staticConfig, Fixtures.staticB)
        XCTAssertEqual(h.controller.applyCalls.count, 4)
    }

    func testMatchingLiveConfigIsNotReapplied() throws {
        let h = EngineHarness()
        try h.store.upsert(WiFiRule(ssid: "Office", mode: .staticIPv4,
                                     staticConfig: Fixtures.staticA, updatedAt: h.t0))
        h.controller.ssid = "Office"
        h.controller.config = Fixtures.manual(Fixtures.staticA)
        XCTAssertEqual(h.engine.tick(now: h.t0), .unchanged)
        XCTAssertTrue(h.controller.applyCalls.isEmpty)
        XCTAssertNil(h.engine.lastError)
        XCTAssertEqual(h.engine.tick(now: h.t0 + 2), .notDue)
        XCTAssertTrue(h.controller.applyCalls.isEmpty)
    }

    func testDifferentManualAddressIsCorrected() throws {
        let h = EngineHarness()
        try h.store.upsert(WiFiRule(ssid: "Office", mode: .staticIPv4,
                                     staticConfig: Fixtures.staticA, updatedAt: h.t0))
        h.controller.ssid = "Office"
        h.controller.config = Fixtures.manual(Fixtures.staticB) // manual, but wrong address
        guard case .applied = h.engine.tick(now: h.t0) else { return XCTFail("应纠正错误的固定 IP") }
        XCTAssertEqual(h.controller.applyCalls.count, 1)
        XCTAssertEqual(h.controller.config, Fixtures.manual(Fixtures.staticA))
    }

    func testDisabledMissingAndDisconnectedStates() throws {
        let h = EngineHarness()
        try h.store.upsert(WiFiRule(ssid: "Home", mode: .dhcp, isEnabled: false, updatedAt: h.t0))
        h.controller.ssid = "Home"
        h.controller.config = Fixtures.manual(Fixtures.staticA)
        XCTAssertEqual(h.engine.tick(now: h.t0), .ruleDisabled)
        XCTAssertTrue(h.controller.applyCalls.isEmpty)
        XCTAssertEqual(h.engine.tick(now: h.t0 + 2), .notDue)

        h.controller.ssid = "Unknown"
        XCTAssertEqual(h.engine.tick(now: h.t0 + 4), .noRule)
        XCTAssertTrue(h.controller.applyCalls.isEmpty)
        XCTAssertEqual(h.engine.tick(now: h.t0 + 6), .notDue)

        h.controller.ssid = nil
        XCTAssertEqual(h.engine.tick(now: h.t0 + 8), .noSSID)
        XCTAssertEqual(h.engine.tick(now: h.t0 + 10), .notDue)
        XCTAssertTrue(h.controller.applyCalls.isEmpty)
    }

    func testFailureRetriesAfterCooldownThenStops() throws {
        let h = EngineHarness()
        try h.store.upsert(WiFiRule(ssid: "Home", mode: .dhcp, updatedAt: h.t0))
        h.controller.ssid = "Home"
        h.controller.config = Fixtures.manual(Fixtures.staticA)
        h.controller.applyError = "setdhcp denied"

        let first = h.engine.tick(now: h.t0)
        guard case .failed(let message) = first else { return XCTFail("应返回失败：\(first)") }
        XCTAssertTrue(message.contains("setdhcp denied"))
        XCTAssertTrue(message.contains("DHCP"))
        XCTAssertTrue(h.controller.applyCalls.isEmpty)
        XCTAssertNotNil(h.engine.lastError)

        // Same SSID before the cooldown: do not spam the command.
        XCTAssertEqual(h.engine.tick(now: h.t0 + 9), .notDue)
        XCTAssertEqual(h.engine.tick(now: h.t0 + 9.9), .notDue)

        // Retry becomes due even though the SSID never changed.
        h.controller.applyError = nil
        let retried = h.engine.tick(now: h.t0 + 10)
        guard case .applied = retried else { return XCTFail("冷却到期应重试：\(retried)") }
        XCTAssertEqual(h.controller.applyCalls.count, 1)
        XCTAssertNil(h.engine.lastError)

        // After success there is no further retry loop.
        XCTAssertEqual(h.engine.tick(now: h.t0 + 3600), .notDue)
        XCTAssertEqual(h.controller.applyCalls.count, 1)
    }

    func testPermanentFailureCanSucceedOnLaterRetry() throws {
        let h = EngineHarness()
        try h.store.upsert(WiFiRule(ssid: "Home", mode: .dhcp, updatedAt: h.t0))
        h.controller.ssid = "Home"
        h.controller.config = Fixtures.manual(Fixtures.staticA)
        h.controller.applyError = "temporary"
        XCTAssertNotNil(h.engine.tick(now: h.t0).failureMessage)
        XCTAssertNotNil(h.engine.tick(now: h.t0 + 10).failureMessage)
        XCTAssertTrue(h.controller.applyCalls.isEmpty)
        h.controller.applyError = nil
        guard case .applied = h.engine.tick(now: h.t0 + 20) else { return XCTFail("第三次尝试应成功") }
        XCTAssertEqual(h.controller.applyCalls.count, 1)
    }

    func testSnapshotFailureUsesCooldownAndDoesNotApply() throws {
        let h = EngineHarness()
        try h.store.upsert(WiFiRule(ssid: "Home", mode: .dhcp, updatedAt: h.t0))
        h.controller.ssid = "Home"
        h.controller.config = Fixtures.manual(Fixtures.staticA)
        h.controller.snapshotError = "getinfo exploded"
        let first = h.engine.tick(now: h.t0)
        XCTAssertTrue(first.failureMessage?.contains("getinfo exploded") == true)
        XCTAssertEqual(h.controller.snapshotCalls, 1)
        XCTAssertEqual(h.engine.tick(now: h.t0 + 2), .notDue)
        XCTAssertEqual(h.controller.snapshotCalls, 1)
        h.controller.snapshotError = nil
        guard case .applied = h.engine.tick(now: h.t0 + 10) else { return XCTFail("应重试成功") }
        XCTAssertEqual(h.controller.applyCalls.count, 1)
    }

    func testSSIDReadFailureSurfacesErrorAndRecovers() throws {
        let h = EngineHarness()
        try h.store.upsert(WiFiRule(ssid: "Home", mode: .dhcp, updatedAt: h.t0))
        h.controller.ssid = "Home"
        h.controller.config = Fixtures.manual(Fixtures.staticA)
        h.controller.ssidReadError = "airport helper unavailable"
        let result = h.engine.tick(now: h.t0)
        XCTAssertTrue(result.failureMessage?.contains("airport helper unavailable") == true)
        XCTAssertNotNil(h.engine.lastError)
        XCTAssertFalse(h.engine.hasObserved)
        XCTAssertTrue(h.controller.applyCalls.isEmpty)

        h.controller.ssidReadError = nil
        guard case .applied = h.engine.tick(now: h.t0 + 2) else { return XCTFail("读取恢复后应正常应用") }
        XCTAssertNil(h.engine.lastError)
        XCTAssertTrue(h.engine.hasObserved)
    }

    func testWakeResetReevaluatesEvenIfConfigDrifted() throws {
        let h = EngineHarness()
        try h.store.upsert(WiFiRule(ssid: "Home", mode: .dhcp, updatedAt: h.t0))
        h.controller.ssid = "Home"
        h.controller.config = Fixtures.manual(Fixtures.staticA)
        guard case .applied = h.engine.tick(now: h.t0) else { return XCTFail("初始应应用") }

        h.engine.resetObservation()
        XCTAssertFalse(h.engine.hasObserved)
        XCTAssertNil(h.engine.lastObservedSSID)
        // Already correct after wake: re-evaluates but does not re-run the command.
        XCTAssertEqual(h.engine.tick(now: h.t0 + 100), .unchanged)
        XCTAssertEqual(h.controller.applyCalls.count, 1)

        // Configuration drifted back to manual on the same SSID; after another wake we notice.
        h.controller.config = Fixtures.manual(Fixtures.staticA)
        h.engine.resetObservation()
        guard case .applied = h.engine.tick(now: h.t0 + 200) else { return XCTFail("唤醒后应重新应用") }
        XCTAssertEqual(h.controller.applyCalls.count, 2)
    }

    func testExplicitApplyWhenAlreadyCorrectDoesNotCallMutator() throws {
        let h = EngineHarness()
        try h.store.upsert(WiFiRule(ssid: "Home", mode: .dhcp, updatedAt: h.t0))
        h.controller.ssid = "Home"
        h.controller.config = Fixtures.dhcp
        XCTAssertEqual(h.engine.applyCurrentRule(for: "Home", now: h.t0), .unchanged)
        XCTAssertTrue(h.controller.applyCalls.isEmpty)
        XCTAssertEqual(h.engine.applyCurrentRule(for: "Missing", now: h.t0), .noRule)
    }

    func testStaticRuleIsReappliedWhenCapturedDNSIsMissing() throws {
        let h = EngineHarness()
        try h.store.upsert(WiFiRule(
            ssid: "Office", mode: .staticIPv4,
            staticConfig: Fixtures.staticWithDNS, updatedAt: h.t0
        ))
        h.controller.ssid = "Office"
        // The IPv4 values match, but macOS dropped the DHCP-provided DNS after setmanual.
        h.controller.config = Fixtures.manual(Fixtures.staticA)
        h.controller.dnsServers = []
        h.controller.searchDomains = []

        guard case .applied = h.engine.tick(now: h.t0) else {
            return XCTFail("IPv4 相同但 DNS 缺失时应重新应用规则")
        }
        XCTAssertEqual(h.controller.applyCalls.count, 1)
        XCTAssertEqual(h.controller.applyCalls.first?.staticConfig, Fixtures.staticWithDNS)
        XCTAssertEqual(h.controller.dnsServers, Fixtures.dns)
        XCTAssertEqual(h.controller.searchDomains, Fixtures.searchDomains)
    }

    func testLegacyStaticRuleIsEnrichedFromLiveDNSBeforeEvaluation() throws {
        let h = EngineHarness()
        try h.store.upsert(WiFiRule(
            ssid: "Office", mode: .staticIPv4,
            staticConfig: Fixtures.staticA, updatedAt: h.t0
        ))
        h.controller.ssid = "Office"
        h.controller.config = Fixtures.manual(Fixtures.staticA)
        h.controller.dnsServers = Fixtures.dns
        h.controller.searchDomains = Fixtures.searchDomains

        XCTAssertEqual(h.engine.tick(now: h.t0), .unchanged)
        XCTAssertTrue(h.controller.applyCalls.isEmpty, "IPv4 与实时 DNS 都一致时不应重跑 networksetup")

        let upgraded = try XCTUnwrap(h.store.rule(for: "Office"))
        XCTAssertEqual(upgraded.staticConfig?.dnsServers, Fixtures.dns)
        XCTAssertEqual(upgraded.staticConfig?.searchDomains, Fixtures.searchDomains)
        let reloaded = RuleStore(fileURL: h.store.fileURL)
        try reloaded.load()
        XCTAssertEqual(reloaded.rule(for: "Office")?.staticConfig?.dnsServers, Fixtures.dns)
        XCTAssertEqual(reloaded.rule(for: "Office")?.staticConfig?.searchDomains, Fixtures.searchDomains)
    }

    func testLegacyStaticRuleCapturesDNSFromCurrentDHCPBeforeSwitching() throws {
        let h = EngineHarness()
        try h.store.upsert(WiFiRule(
            ssid: "Office", mode: .staticIPv4,
            staticConfig: Fixtures.staticA, updatedAt: h.t0
        ))
        h.controller.ssid = "Office"
        h.controller.config = Fixtures.dhcp
        h.controller.dnsServers = Fixtures.dns
        h.controller.searchDomains = Fixtures.searchDomains

        guard case .applied = h.engine.tick(now: h.t0) else {
            return XCTFail("旧规则缺少 DNS 时应在切换前从当前 DHCP 配置补全")
        }
        XCTAssertEqual(h.controller.applyCalls.count, 1)
        XCTAssertEqual(h.controller.applyCalls.first?.staticConfig, Fixtures.staticWithDNS)

        let saved = try XCTUnwrap(h.store.rule(for: "Office"))
        XCTAssertEqual(saved.staticConfig?.dnsServers, Fixtures.dns)
        XCTAssertEqual(saved.staticConfig?.searchDomains, Fixtures.searchDomains)
        XCTAssertEqual(h.controller.dnsServers, Fixtures.dns)
        XCTAssertEqual(h.controller.searchDomains, Fixtures.searchDomains)
    }
}

// MARK: - HelperService request handling

final class HelperServiceTests: SelfTestCase {
    private var directory: URL!
    private var store: RuleStore!
    private var controller: StubWiFiController!
    private var service: HelperService!
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    func setUp() throws {
        let made = makeTempStoreForEngine()
        directory = made.1
        store = made.0
        controller = StubWiFiController()
        service = HelperService(controller: controller, store: store,
                                version: "1.0.0-test", retryInterval: 10)
    }

    func tearDown() throws {
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    func testSaveCurrentStaticCapturesLiveConfigWithoutTrustingClient() throws {
        controller.ssid = "Office"
        controller.config = Fixtures.manual(Fixtures.staticA)
        // Note: the request has no IP fields at all; the helper reads the real snapshot.
        let response = service.handle(HelperRequest(action: .saveCurrent, ssid: "Office", mode: .staticIPv4), now: t0)
        XCTAssertTrue(response.ok, response.error ?? "")
        XCTAssertEqual(response.message, "已保存；当前网络已经是所选配置，无需重复设置。")
        XCTAssertEqual(store.rules.count, 1)
        let rule = try XCTUnwrap(store.rule(for: "Office"))
        XCTAssertEqual(rule.mode, .staticIPv4)
        XCTAssertEqual(rule.staticConfig, Fixtures.staticA)
        XCTAssertTrue(rule.isEnabled)
        XCTAssertTrue(controller.applyCalls.isEmpty, "当前配置已一致，不应重复调用 networksetup")
        XCTAssertEqual(response.status?.rules, [rule])
        XCTAssertEqual(response.status?.snapshot?.ssid, "Office")
        XCTAssertEqual(response.status?.lastError, nil)

        // Persisted on disk as well.
        let reloaded = RuleStore(fileURL: store.fileURL)
        try reloaded.load()
        XCTAssertEqual(reloaded.rules, [rule])
    }

    func testSaveCurrentStaticCapturesEffectiveDNSAndSearchDomains() throws {
        controller.ssid = "Office"
        controller.config = Fixtures.dhcp
        controller.dnsServers = Fixtures.dns
        controller.searchDomains = Fixtures.searchDomains

        let response = service.handle(
            HelperRequest(action: .saveCurrent, ssid: "Office", mode: .staticIPv4),
            now: t0
        )
        XCTAssertTrue(response.ok, response.error ?? "")
        XCTAssertEqual(response.message, "已保存并立即应用：已固定为 192.168.4.185。")

        let rule = try XCTUnwrap(store.rule(for: "Office"))
        XCTAssertEqual(rule.staticConfig, Fixtures.staticWithDNS)
        XCTAssertEqual(rule.staticConfig?.dnsServers, ["114.114.114.114"])
        XCTAssertEqual(rule.staticConfig?.searchDomains, ["lan"])
        XCTAssertEqual(controller.applyCalls.count, 1)
        XCTAssertEqual(controller.applyCalls.first?.staticConfig, Fixtures.staticWithDNS)
        XCTAssertEqual(response.status?.snapshot?.config?.mode, .manual)
        XCTAssertEqual(response.status?.snapshot?.dnsServers, Fixtures.dns)
        XCTAssertEqual(response.status?.snapshot?.searchDomains, Fixtures.searchDomains)

        let reloaded = RuleStore(fileURL: store.fileURL)
        try reloaded.load()
        XCTAssertEqual(reloaded.rule(for: "Office")?.staticConfig, Fixtures.staticWithDNS)
    }

    func testSaveCurrentDHCPFromManualActuallySwitchesOnce() throws {
        controller.ssid = "Cafe"
        controller.config = Fixtures.manual(Fixtures.staticA)
        let response = service.handle(HelperRequest(action: .saveCurrent, ssid: "Cafe", mode: .dhcp), now: t0)
        XCTAssertTrue(response.ok, response.error ?? "")
        XCTAssertEqual(store.rule(for: "Cafe")?.mode, .dhcp)
        XCTAssertNil(store.rule(for: "Cafe")?.staticConfig)
        XCTAssertEqual(controller.applyCalls.count, 1)
        XCTAssertEqual(controller.applyCalls.first?.mode, .dhcp)
        XCTAssertEqual(response.message, "已保存并立即应用：已切换为自动获取 IP（DHCP）。")
        XCTAssertEqual(response.status?.lastApplication?.ssid, "Cafe")
        XCTAssertEqual(response.status?.lastApplication?.appliedAt, t0)

        // The next automatic tick stays quiet.
        XCTAssertEqual(service.tick(now: t0 + 2), .notDue)
        XCTAssertEqual(controller.applyCalls.count, 1)
    }

    func testSaveCurrentRejectsStaleSSIDAndCannotPersistPartialState() throws {
        controller.ssid = "Actual"
        controller.config = Fixtures.manual(Fixtures.staticA)
        let stale = service.handle(HelperRequest(action: .saveCurrent, ssid: "Requested", mode: .dhcp), now: t0)
        XCTAssertFalse(stale.ok)
        XCTAssertTrue(stale.error?.contains("请先连接到") == true)
        XCTAssertEqual(store.rules, [])
        XCTAssertTrue(controller.applyCalls.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.fileURL.path))
    }

    func testSaveStaticRejectsMissingRouterButDHCPStillWorks() throws {
        controller.ssid = "Office"
        controller.config = IPv4Config(mode: .manual, ipAddress: "10.20.30.40",
                                      subnetMask: "255.255.255.0", router: nil)
        let badStatic = service.handle(HelperRequest(action: .saveCurrent, ssid: "Office", mode: .staticIPv4), now: t0)
        XCTAssertFalse(badStatic.ok)
        XCTAssertTrue(badStatic.error?.contains("完整、有效的 IPv4") == true)
        XCTAssertTrue(store.rules.isEmpty)
        XCTAssertTrue(controller.applyCalls.isEmpty)

        let dhcp = service.handle(HelperRequest(action: .saveCurrent, ssid: "Office", mode: .dhcp), now: t0 + 1)
        XCTAssertTrue(dhcp.ok, dhcp.error ?? "")
        XCTAssertEqual(controller.applyCalls.count, 1)
        XCTAssertEqual(store.rule(for: "Office")?.mode, .dhcp)
        XCTAssertEqual(controller.config?.mode, .dhcp)
    }

    func testSaveStaticRejectsInvalidDHCPAddress() throws {
        controller.ssid = "Home"
        controller.config = IPv4Config(mode: .dhcp, ipAddress: "169.254.3.4",
                                      subnetMask: "255.255.0.0", router: "0.0.0.0")
        let response = service.handle(HelperRequest(action: .saveCurrent, ssid: "Home", mode: .staticIPv4), now: t0)
        XCTAssertFalse(response.ok)
        XCTAssertTrue(store.rules.isEmpty)
        XCTAssertTrue(controller.applyCalls.isEmpty)
    }

    func testSaveFailureAfterMutationReportsErrorButKeepsRuleForRetry() throws {
        controller.ssid = "Home"
        controller.config = Fixtures.manual(Fixtures.staticA)
        controller.applyError = "not authorized"
        let response = service.handle(HelperRequest(action: .saveCurrent, ssid: "Home", mode: .dhcp), now: t0)
        XCTAssertFalse(response.ok)
        XCTAssertEqual(response.message, "规则已保存，但未能立即应用。")
        XCTAssertTrue(response.error?.contains("not authorized") == true)
        XCTAssertEqual(store.rule(for: "Home")?.mode, .dhcp)
        XCTAssertNotNil(response.status?.lastError)
        XCTAssertNil(response.status?.lastApplication)

        controller.applyError = nil
        guard case .applied = service.tick(now: t0 + 10) else { return XCTFail("冷却后应重试并成功") }
        XCTAssertEqual(controller.applyCalls.count, 1)
        XCTAssertNil(service.status().lastError)
        XCTAssertEqual(controller.config, Fixtures.dhcp)
    }

    func testDisableDoesNotTouchNetworkAndEnableReappliesToCurrentSSID() throws {
        controller.ssid = "Home"
        controller.config = Fixtures.manual(Fixtures.staticA)
        let saved = service.handle(HelperRequest(action: .saveCurrent, ssid: "Home", mode: .staticIPv4), now: t0)
        XCTAssertTrue(saved.ok, saved.error ?? "")
        XCTAssertTrue(controller.applyCalls.isEmpty)

        let disabled = service.handle(HelperRequest(action: .setEnabled, ssid: "Home", enabled: false), now: t0 + 1)
        XCTAssertTrue(disabled.ok)
        XCTAssertEqual(store.rule(for: "Home")?.isEnabled, false)
        XCTAssertEqual(disabled.message, "已停用「Home」的规则；当前网络设置不会改变。")
        XCTAssertTrue(controller.applyCalls.isEmpty)

        // While disabled, automatic ticks never apply it.
        XCTAssertEqual(service.tick(now: t0 + 2), .notDue)
        controller.config = Fixtures.dhcp
        service.resetObservation()
        XCTAssertEqual(service.tick(now: t0 + 3), .ruleDisabled)
        XCTAssertTrue(controller.applyCalls.isEmpty)

        let enabled = service.handle(HelperRequest(action: .setEnabled, ssid: "Home", enabled: true), now: t0 + 4)
        XCTAssertTrue(enabled.ok, enabled.error ?? "")
        XCTAssertEqual(store.rule(for: "Home")?.isEnabled, true)
        XCTAssertEqual(controller.applyCalls.count, 1)
        XCTAssertEqual(controller.applyCalls.last?.staticConfig, Fixtures.staticA)
        XCTAssertEqual(enabled.message, "已启用并立即应用：已固定为 192.168.4.185。")
        XCTAssertEqual(controller.config, Fixtures.manual(Fixtures.staticA))
        XCTAssertEqual(service.tick(now: t0 + 6), .notDue)
        XCTAssertEqual(controller.applyCalls.count, 1)
    }

    func testEnablingRuleForAnotherSSIDDefersUntilConnected() throws {
        controller.ssid = "Other"
        controller.config = Fixtures.dhcp
        // Seed a disabled rule via the store, then enable through the request path.
        try store.upsert(WiFiRule(ssid: "Home", mode: .staticIPv4,
                                   staticConfig: Fixtures.staticA, isEnabled: false, updatedAt: t0))
        let enabled = service.handle(HelperRequest(action: .setEnabled, ssid: "Home", enabled: true), now: t0 + 1)
        XCTAssertTrue(enabled.ok, enabled.error ?? "")
        XCTAssertEqual(enabled.message, "已启用，将在连接到该 Wi‑Fi 时自动应用。")
        XCTAssertTrue(controller.applyCalls.isEmpty)
        XCTAssertEqual(store.rule(for: "Home")?.isEnabled, true)
    }

    func testDeleteRemovesRuleOnlyAndRejectsUnknownSSID() throws {
        controller.ssid = "Home"
        controller.config = Fixtures.manual(Fixtures.staticA)
        let saved = service.handle(HelperRequest(action: .saveCurrent, ssid: "Home", mode: .staticIPv4), now: t0)
        XCTAssertTrue(saved.ok)
        let deleted = service.handle(HelperRequest(action: .delete, ssid: "Home"), now: t0 + 1)
        XCTAssertTrue(deleted.ok, deleted.error ?? "")
        XCTAssertEqual(deleted.message, "已删除「Home」的规则；当前网络设置保持不变。")
        XCTAssertTrue(store.rules.isEmpty)
        XCTAssertTrue(controller.applyCalls.isEmpty)
        XCTAssertEqual(controller.config, Fixtures.manual(Fixtures.staticA))

        let missing = service.handle(HelperRequest(action: .delete, ssid: "Home"), now: t0 + 2)
        XCTAssertFalse(missing.ok)
        XCTAssertTrue(missing.error?.contains("未找到") == true)
    }

    func testStatusReportsSnapshotErrorsAndRules() throws {
        try store.upsert(WiFiRule(ssid: "Home", mode: .dhcp, updatedAt: t0))
        controller.ssid = "Home"
        controller.config = Fixtures.dhcp
        controller.snapshotError = "cannot read configuration"
        let failed = service.handle(HelperRequest(action: .status), now: t0)
        XCTAssertTrue(failed.ok)
        XCTAssertNil(failed.status?.snapshot)
        XCTAssertTrue(failed.status?.snapshotError?.contains("cannot read configuration") == true)
        XCTAssertEqual(failed.status?.rules.count, 1)
        XCTAssertEqual(failed.status?.version, "1.0.0-test")

        controller.snapshotError = nil
        let ok = service.handle(HelperRequest(action: .status), now: t0 + 1)
        XCTAssertEqual(ok.status?.snapshot?.config, Fixtures.dhcp)
        XCTAssertNil(ok.status?.snapshotError)
        XCTAssertNil(ok.error)
    }

    func testMalformedRequestsFailSafely() {
        for request in [
            HelperRequest(action: .saveCurrent),
            HelperRequest(action: .saveCurrent, ssid: "Home"),
            HelperRequest(action: .setEnabled, ssid: "Home"),
            HelperRequest(action: .delete),
        ] {
            let response = service.handle(request, now: t0)
            XCTAssertFalse(response.ok)
            XCTAssertNotNil(response.error)
            XCTAssertTrue(store.rules.isEmpty)
            XCTAssertTrue(controller.applyCalls.isEmpty)
        }
    }

    func testEnvelopeRoundTrip() throws {
        let request = HelperRequest(action: .saveCurrent, ssid: "咖啡馆 5G", mode: .staticIPv4)
        let decoded = try HelperCodec.decode(HelperRequest.self, from: try HelperCodec.encode(request))
        XCTAssertEqual(decoded, request)

        let status = HelperStatus(
            version: "1.0.0",
            snapshot: WiFiSnapshot(ssid: "咖啡馆 5G", interfaceName: "en0", serviceName: "Wi-Fi", config: Fixtures.dhcp),
            rules: [WiFiRule(ssid: "咖啡馆 5G", mode: .staticIPv4, staticConfig: Fixtures.staticA, updatedAt: t0)],
            lastApplication: LastApplication(ssid: "咖啡馆 5G", mode: .dhcp, appliedAt: t0, detail: "已切换"),
            lastError: nil
        )
        let response = HelperResponse(ok: true, message: "已保存", status: status)
        let roundTrip = try HelperCodec.decode(HelperResponse.self, from: try HelperCodec.encode(response))
        XCTAssertEqual(roundTrip, response)
    }
}

// MARK: - Networksetup command construction

final class NetworksetupControllerTests: SelfTestCase {
    private enum RunnerError: Error { case denied }

    private final class RecordingRunner: CommandRunning, @unchecked Sendable {
        var calls: [[String]] = []
        var responses: [String: CommandResult] = [:]
        var failApply = false

        func run(executable: String, arguments: [String]) throws -> CommandResult {
            calls.append(arguments)
            if failApply, arguments.first == "-setdhcp" || arguments.first == "-setmanual" {
                return CommandResult(standardOutput: "", standardError: "not authorized\n", terminationStatus: 1)
            }
            if let key = arguments.first, let response = responses[key] { return response }
            return CommandResult(standardOutput: "", standardError: "", terminationStatus: 0)
        }
    }

    private let hardware = "Hardware Port: Wi-Fi\nDevice: en0\n"
    private let order = "(1) Office WLAN\n(Hardware Port: Wi-Fi, Device: en0)\n"

    private func makeController(_ runner: RecordingRunner) -> NetworksetupWiFiController {
        runner.responses["-listallhardwareports"] = CommandResult(standardOutput: hardware, standardError: "", terminationStatus: 0)
        runner.responses["-listnetworkserviceorder"] = CommandResult(standardOutput: order, standardError: "", terminationStatus: 0)
        return NetworksetupWiFiController(runner: runner, networksetupPath: "/usr/sbin/networksetup")
    }

    func testApplyDHCPRestoresAutomaticAddressAndDNS() throws {
        let runner = RecordingRunner()
        let controller = makeController(runner)
        try controller.apply(WiFiRule(ssid: "Home", mode: .dhcp))
        XCTAssertEqual(runner.calls, [
            ["-listallhardwareports"], ["-listnetworkserviceorder"],
            ["-setdhcp", "Office WLAN"],
            ["-setdnsservers", "Office WLAN", "Empty"],
            ["-setsearchdomains", "Office WLAN", "Empty"],
        ])
    }

    func testApplyStaticUsesThreeValidatedValuesAndCachesService() throws {
        let runner = RecordingRunner()
        let controller = makeController(runner)
        let rule = WiFiRule(ssid: "Office", mode: .staticIPv4, staticConfig: Fixtures.staticA)
        try controller.apply(rule)
        try controller.apply(WiFiRule(ssid: "Office", mode: .dhcp))
        XCTAssertEqual(runner.calls, [
            ["-listallhardwareports"], ["-listnetworkserviceorder"],
            ["-setmanual", "Office WLAN", "192.168.4.185", "255.255.252.0", "192.168.4.1"],
            ["-setdhcp", "Office WLAN"],
            ["-setdnsservers", "Office WLAN", "Empty"],
            ["-setsearchdomains", "Office WLAN", "Empty"],
        ])
    }

    func testApplyStaticWithCapturedDNSRestoresServersAndSearchDomains() throws {
        let runner = RecordingRunner()
        let controller = makeController(runner)
        let rule = WiFiRule(ssid: "Office", mode: .staticIPv4, staticConfig: Fixtures.staticWithDNS)
        try controller.apply(rule)
        XCTAssertEqual(runner.calls, [
            ["-listallhardwareports"], ["-listnetworkserviceorder"],
            ["-setmanual", "Office WLAN", "192.168.4.185", "255.255.252.0", "192.168.4.1"],
            ["-setdnsservers", "Office WLAN", "114.114.114.114"],
            ["-setsearchdomains", "Office WLAN", "lan"],
        ])
    }

    func testApplyRejectsInvalidRuleBeforeRunningAnyCommand() {
        let runner = RecordingRunner()
        let controller = makeController(runner)
        XCTAssertThrowsError(try controller.apply(WiFiRule(ssid: "Office", mode: .staticIPv4)))
        XCTAssertTrue(runner.calls.isEmpty)
    }

    func testApplySurfacesNonzeroExitAsLocalizedError() {
        let runner = RecordingRunner()
        runner.failApply = true
        let controller = makeController(runner)
        XCTAssertThrowsError(try controller.apply(WiFiRule(ssid: "Home", mode: .dhcp))) { error in
            XCTAssertEqual(error as? NetworkError, .commandFailed(tool: "networksetup", status: 1, message: "not authorized"))
            XCTAssertTrue(error.localizedDescription.contains("not authorized"))
        }
    }

    func testSnapshotReadsSSIDAndInfoFromDetectedService() throws {
        let runner = RecordingRunner()
        let controller = makeController(runner)
        runner.responses["-getairportnetwork"] = CommandResult(
            standardOutput: "Current Wi-Fi Network: Home 5G\n", standardError: "", terminationStatus: 0
        )
        runner.responses["-getinfo"] = CommandResult(
            standardOutput: "DHCP Configuration\nIP address: 192.168.4.185\nSubnet mask: 255.255.252.0\nRouter: 192.168.4.1\n",
            standardError: "", terminationStatus: 0
        )
        let snapshot = try controller.snapshot()
        XCTAssertEqual(snapshot.ssid, "Home 5G")
        XCTAssertEqual(snapshot.interfaceName, "en0")
        XCTAssertEqual(snapshot.serviceName, "Office WLAN")
        XCTAssertEqual(snapshot.config, Fixtures.dhcp)
        XCTAssertEqual(runner.calls, [
            ["-listallhardwareports"], ["-listnetworkserviceorder"],
            ["-getairportnetwork", "en0"], ["-getinfo", "Office WLAN"], ["--dns"],
        ])
    }

    func testSnapshotCapturesEffectiveDNSFromScutil() throws {
        let runner = RecordingRunner()
        let controller = makeController(runner)
        runner.responses["-getairportnetwork"] = CommandResult(
            standardOutput: "Current Wi-Fi Network: Home 5G\n", standardError: "", terminationStatus: 0
        )
        runner.responses["-getinfo"] = CommandResult(
            standardOutput: "DHCP Configuration\nIP address: 192.168.4.185\nSubnet mask: 255.255.252.0\nRouter: 192.168.4.1\n",
            standardError: "", terminationStatus: 0
        )
        runner.responses["--dns"] = CommandResult(
            standardOutput: """
            DNS configuration

            resolver #1
              search domain[0] : lan
              search domain[1] : corp.local
              nameserver[0] : 114.114.114.114
              nameserver[1] : 8.8.8.8
              if_index : 15 (en0)
              flags    : Request A records

            resolver #2
              nameserver[0] : 10.0.0.53
              if_index : 9 (en1)
            """,
            standardError: "", terminationStatus: 0
        )

        let snapshot = try controller.snapshot()
        XCTAssertEqual(snapshot.ssid, "Home 5G")
        XCTAssertEqual(snapshot.config, Fixtures.dhcp)
        XCTAssertEqual(snapshot.dnsServers, ["114.114.114.114", "8.8.8.8"])
        XCTAssertEqual(snapshot.searchDomains, ["lan", "corp.local"])
        XCTAssertEqual(runner.calls, [
            ["-listallhardwareports"], ["-listnetworkserviceorder"],
            ["-getairportnetwork", "en0"], ["-getinfo", "Office WLAN"], ["--dns"],
        ])
    }

    func testDisconnectedSSIDReturnsNil() throws {
        let runner = RecordingRunner()
        let controller = makeController(runner)
        runner.responses["-getairportnetwork"] = CommandResult(
            standardOutput: "", standardError: "You are not associated with an AirPort network.\n", terminationStatus: 0
        )
        XCTAssertNil(try controller.currentSSID())
        runner.responses["-getairportnetwork"] = CommandResult(
            standardOutput: "Current Wi-Fi Network: <redacted>\n", standardError: "", terminationStatus: 0
        )
        XCTAssertNil(try controller.currentSSID())
    }
}

// MARK: - SSID reports from the menu bar app (Location Services workaround)

private final class TestClock {
    var now: Date

    init(_ now: Date) {
        self.now = now
    }
}

private final class ManualRuleTestHarness {
    let clock: TestClock
    let base = StubWiFiController()
    let controller: ReportedSSIDController
    let store: RuleStore
    let directory: URL
    let service: HelperService

    init() throws {
        let t0 = Date(timeIntervalSince1970: 1_900_000_000)
        clock = TestClock(t0)
        let made = makeTempStoreForEngine()
        store = made.0
        directory = made.1
        let clock = self.clock
        controller = ReportedSSIDController(base: base, maxAge: 20, now: { clock.now })
        service = HelperService(controller: controller, store: store, version: "1.2.0-test", retryInterval: 10)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }
}

final class ReportedSSIDControllerTests: SelfTestCase {
    func testReportSuppliesSSIDWhenBaseCannotReadItAndExpires() throws {
        let clock = TestClock(Date(timeIntervalSince1970: 1_900_000_000))
        let base = StubWiFiController()
        base.ssid = nil
        base.config = Fixtures.dhcp
        let controller = ReportedSSIDController(base: base, maxAge: 20, now: { clock.now })

        XCTAssertNil(try controller.currentSSID())
        XCTAssertNil(try controller.snapshot().ssid)

        controller.updateReportedSSID("SampleWiFi-5G")
        XCTAssertEqual(try controller.currentSSID(), "SampleWiFi-5G")
        let snapshot = try controller.snapshot()
        XCTAssertEqual(snapshot.ssid, "SampleWiFi-5G")
        XCTAssertEqual(snapshot.config, Fixtures.dhcp)
        XCTAssertEqual(snapshot.interfaceName, "en0")

        clock.now = clock.now.addingTimeInterval(19)
        XCTAssertEqual(try controller.currentSSID(), "SampleWiFi-5G")
        clock.now = clock.now.addingTimeInterval(2)
        XCTAssertNil(try controller.currentSSID())
        XCTAssertNil(try controller.snapshot().ssid)
    }

    func testClearingOrExpiringReportFallsBackToBaseSSID() throws {
        let clock = TestClock(Date(timeIntervalSince1970: 1_900_000_000))
        let base = StubWiFiController()
        base.ssid = "Base-Network"
        base.config = Fixtures.dhcp
        let controller = ReportedSSIDController(base: base, maxAge: 20, now: { clock.now })

        XCTAssertEqual(try controller.currentSSID(), "Base-Network")
        controller.updateReportedSSID("Override-Network")
        XCTAssertEqual(try controller.currentSSID(), "Override-Network")
        XCTAssertEqual(try controller.snapshot().ssid, "Override-Network")

        controller.updateReportedSSID(nil)
        XCTAssertEqual(try controller.currentSSID(), "Base-Network")
        XCTAssertEqual(try controller.snapshot().ssid, "Base-Network")

        controller.updateReportedSSID("Override-Again")
        clock.now = clock.now.addingTimeInterval(21)
        XCTAssertEqual(try controller.currentSSID(), "Base-Network")
        XCTAssertEqual(try controller.snapshot().ssid, "Base-Network")
    }

    func testApplyAndFailuresPassThroughToBaseController() throws {
        let clock = TestClock(Date(timeIntervalSince1970: 1_900_000_000))
        let base = StubWiFiController()
        base.ssid = nil
        base.config = Fixtures.manual(Fixtures.staticA)
        let controller = ReportedSSIDController(base: base, maxAge: 20, now: { clock.now })
        controller.updateReportedSSID("Office")

        let rule = WiFiRule(ssid: "Office", mode: .dhcp)
        try controller.apply(rule)
        XCTAssertEqual(base.applyCalls, [rule])
        XCTAssertEqual(base.config, Fixtures.dhcp)

        base.applyError = "setdhcp denied"
        XCTAssertThrowsError(try controller.apply(rule))
        XCTAssertNotNil(base.applyError)
    }
}

final class ManualRuleAndSSIDReportTests: SelfTestCase {
    private var h: ManualRuleTestHarness!

    func setUp() throws {
        h = try ManualRuleTestHarness()
    }

    func tearDown() throws {
        h = nil
    }

    func testManualDHCPAndStaticRulesCanBeSavedWhileDisconnected() throws {
        h.base.ssid = nil
        h.base.config = Fixtures.dhcp

        let dhcp = h.service.handle(
            HelperRequest(action: .saveManual, ssid: "FutureNet", mode: .dhcp),
            now: h.clock.now
        )
        XCTAssertTrue(dhcp.ok, dhcp.error ?? "")
        XCTAssertEqual(dhcp.message, "规则已保存，将在连接到该 Wi‑Fi 时自动应用。")
        let dhcpRule = try XCTUnwrap(h.store.rule(for: "FutureNet"))
        XCTAssertEqual(dhcpRule.mode, .dhcp)
        XCTAssertNil(dhcpRule.staticConfig)
        XCTAssertTrue(dhcpRule.isEnabled)
        XCTAssertTrue(h.base.applyCalls.isEmpty)

        let later = h.clock.now.addingTimeInterval(5)
        let manual = h.service.handle(
            HelperRequest(action: .saveManual, ssid: "Office-Manual", mode: .staticIPv4, staticConfig: Fixtures.staticB),
            now: later
        )
        XCTAssertTrue(manual.ok, manual.error ?? "")
        let manualRule = try XCTUnwrap(h.store.rule(for: "Office-Manual"))
        XCTAssertEqual(manualRule.mode, .staticIPv4)
        XCTAssertEqual(manualRule.staticConfig, Fixtures.staticB)
        XCTAssertTrue(manualRule.isEnabled)
        XCTAssertEqual(manualRule.updatedAt, later)
        XCTAssertTrue(h.base.applyCalls.isEmpty)
        XCTAssertEqual(h.service.status().rules.count, 2)
    }

    func testManualRuleRejectsDuplicatesAndInvalidStaticConfiguration() throws {
        h.base.ssid = nil
        h.base.config = Fixtures.dhcp
        let first = h.service.handle(
            HelperRequest(action: .saveManual, ssid: "DupNet", mode: .dhcp),
            now: h.clock.now
        )
        XCTAssertTrue(first.ok)

        let duplicate = h.service.handle(
            HelperRequest(action: .saveManual, ssid: "DupNet", mode: .staticIPv4, staticConfig: Fixtures.staticA),
            now: h.clock.now.addingTimeInterval(1)
        )
        XCTAssertFalse(duplicate.ok)
        XCTAssertTrue(duplicate.error?.contains("已存在") == true)
        XCTAssertEqual(h.store.rule(for: "DupNet")?.mode, .dhcp)
        XCTAssertEqual(h.store.rules.count, 1)

        let missing = h.service.handle(
            HelperRequest(action: .saveManual, ssid: "NoConfig", mode: .staticIPv4),
            now: h.clock.now
        )
        XCTAssertFalse(missing.ok)
        XCTAssertNil(h.store.rule(for: "NoConfig"))

        let badAddress = StaticIPv4Config(ipAddress: "169.254.1.2", subnetMask: "255.255.255.0", router: "192.168.1.1")
        let invalid = h.service.handle(
            HelperRequest(action: .saveManual, ssid: "BadStatic", mode: .staticIPv4, staticConfig: badAddress),
            now: h.clock.now
        )
        XCTAssertFalse(invalid.ok)
        XCTAssertNil(h.store.rule(for: "BadStatic"))

        let empty = h.service.handle(
            HelperRequest(action: .saveManual, ssid: "", mode: .dhcp),
            now: h.clock.now
        )
        XCTAssertFalse(empty.ok)
        XCTAssertEqual(h.store.rules.count, 1)
        XCTAssertTrue(h.base.applyCalls.isEmpty)
    }

    func testManualRuleAppliesImmediatelyWhenReportedSSIDMatches() throws {
        h.base.ssid = nil
        h.base.config = Fixtures.manual(Fixtures.staticA)

        let report = h.service.handle(
            HelperRequest(action: .reportSSID, ssid: "Office"),
            now: h.clock.now
        )
        XCTAssertTrue(report.ok, report.error ?? "")
        XCTAssertEqual(report.status?.snapshot?.ssid, "Office")
        XCTAssertTrue(h.base.applyCalls.isEmpty)

        let saved = h.service.handle(
            HelperRequest(action: .saveManual, ssid: "Office", mode: .dhcp),
            now: h.clock.now.addingTimeInterval(1)
        )
        XCTAssertTrue(saved.ok, saved.error ?? "")
        XCTAssertTrue(saved.message?.contains("已保存并立即应用") == true)
        XCTAssertEqual(h.base.applyCalls.count, 1)
        XCTAssertEqual(h.base.applyCalls.first?.mode, .dhcp)
        XCTAssertEqual(saved.status?.lastApplication?.ssid, "Office")
        XCTAssertEqual(h.base.config, Fixtures.dhcp)
    }

    func testReportedSSIDIsUsedForStatusAndTriggersRuleOnce() throws {
        h.base.ssid = nil
        h.base.config = Fixtures.manual(Fixtures.staticA)
        try h.store.upsert(WiFiRule(
            ssid: "SampleWiFi-5G",
            mode: .dhcp,
            updatedAt: h.clock.now
        ))

        let before = h.service.handle(HelperRequest(action: .status), now: h.clock.now).status
        XCTAssertNil(before?.snapshot?.ssid)
        XCTAssertEqual(before?.snapshot?.config, Fixtures.manual(Fixtures.staticA))

        let report = h.service.handle(
            HelperRequest(action: .reportSSID, ssid: "SampleWiFi-5G"),
            now: h.clock.now
        )
        XCTAssertTrue(report.ok, report.error ?? "")
        XCTAssertEqual(report.status?.snapshot?.ssid, "SampleWiFi-5G")
        XCTAssertEqual(report.status?.snapshot?.config, Fixtures.dhcp)
        XCTAssertEqual(h.base.applyCalls.count, 1)
        XCTAssertEqual(report.status?.lastApplication?.mode, .dhcp)

        let second = h.service.handle(
            HelperRequest(action: .reportSSID, ssid: "SampleWiFi-5G"),
            now: h.clock.now.addingTimeInterval(2)
        )
        XCTAssertEqual(h.base.applyCalls.count, 1)
        XCTAssertEqual(second.status?.snapshot?.ssid, "SampleWiFi-5G")

        // No report for longer than maxAge: the helper must not keep a stale SSID.
        let later = h.clock.now.addingTimeInterval(25)
        h.clock.now = later
        XCTAssertEqual(h.service.tick(now: later), .noSSID)
        XCTAssertNil(h.service.status().snapshot?.ssid)
        XCTAssertEqual(h.base.applyCalls.count, 1)
    }

    func testReportOfADifferentSSIDTriggersThatNetworksRule() throws {
        h.base.ssid = nil
        h.base.config = Fixtures.dhcp
        try h.store.upsert(WiFiRule(ssid: "Cafe", mode: .staticIPv4, staticConfig: Fixtures.staticB, updatedAt: h.clock.now))

        let report = h.service.handle(
            HelperRequest(action: .reportSSID, ssid: "Cafe"),
            now: h.clock.now
        )
        XCTAssertTrue(report.ok, report.error ?? "")
        XCTAssertEqual(h.base.applyCalls.count, 1)
        XCTAssertEqual(h.base.applyCalls.first?.mode, .staticIPv4)
        XCTAssertEqual(h.base.applyCalls.first?.staticConfig, Fixtures.staticB)
        XCTAssertEqual(h.base.config, Fixtures.manual(Fixtures.staticB))
        XCTAssertEqual(report.status?.snapshot?.config?.mode, .manual)
    }

    func testNilReportFallsBackToBaseSourceAndDoesNotApplyStaleRule() throws {
        h.base.ssid = "BaseNet"
        h.base.config = Fixtures.manual(Fixtures.staticA)
        try h.store.upsert(WiFiRule(ssid: "BaseNet", mode: .dhcp, updatedAt: h.clock.now))
        try h.store.upsert(WiFiRule(ssid: "ReportedNet", mode: .dhcp, updatedAt: h.clock.now))

        let first = h.service.handle(
            HelperRequest(action: .reportSSID, ssid: "ReportedNet"),
            now: h.clock.now
        )
        XCTAssertEqual(first.status?.snapshot?.ssid, "ReportedNet")
        XCTAssertEqual(h.base.applyCalls.count, 1)
        XCTAssertEqual(h.base.applyCalls.last?.ssid, "ReportedNet")

        // Base says the Mac is on BaseNet while the app could not read a name. The report
        // is cleared, so BaseNet becomes visible again and its own rule runs once.
        h.base.config = Fixtures.manual(Fixtures.staticA)
        let cleared = h.service.handle(
            HelperRequest(action: .reportSSID, ssid: nil),
            now: h.clock.now.addingTimeInterval(1)
        )
        XCTAssertEqual(cleared.status?.snapshot?.ssid, "BaseNet")
        XCTAssertEqual(h.base.applyCalls.count, 2)
        XCTAssertEqual(h.base.applyCalls.last?.ssid, "BaseNet")
        XCTAssertEqual(h.base.applyCalls.last?.mode, .dhcp)
    }

    func testManualRuleEnvelopeRoundTripsWithStaticConfig() throws {
        let request = HelperRequest(
            action: .saveManual,
            ssid: "StaticNet",
            mode: .staticIPv4,
            staticConfig: Fixtures.staticB
        )
        let decoded = try HelperCodec.decode(HelperRequest.self, from: try HelperCodec.encode(request))
        XCTAssertEqual(decoded, request)
        XCTAssertEqual(decoded.staticConfig, Fixtures.staticB)
    }

    func testSnapshotAndRuleRoundTripCapturedDNSSettings() throws {
        let capture = WiFiSnapshot(
            ssid: "Office",
            interfaceName: "en0",
            serviceName: "WiFi",
            config: Fixtures.dhcp,
            dnsServers: ["114.114.114.114", "2001:4860:4860::8888"],
            searchDomains: ["lan", "corp.example.com"]
        )
        let snapshot = try HelperCodec.decode(
            WiFiSnapshot.self,
            from: try HelperCodec.encode(capture)
        )
        XCTAssertEqual(snapshot, capture)
        XCTAssertEqual(snapshot.dnsServers, ["114.114.114.114", "2001:4860:4860::8888"])
        XCTAssertEqual(snapshot.searchDomains, ["lan", "corp.example.com"])

        let config = StaticIPv4Config(
            ipAddress: "192.168.4.185", subnetMask: "255.255.252.0", router: "192.168.4.1",
            dnsServers: ["114.114.114.114"], searchDomains: ["lan"]
        )
        let request = HelperRequest(
            action: .saveManual, ssid: "Office", mode: .staticIPv4, staticConfig: config
        )
        let decoded = try HelperCodec.decode(HelperRequest.self, from: try HelperCodec.encode(request))
        XCTAssertEqual(decoded, request)
        XCTAssertEqual(decoded.staticConfig?.dnsServers, ["114.114.114.114"])
        XCTAssertEqual(decoded.staticConfig?.searchDomains, ["lan"])
    }
}
