import Foundation
import WiFiSwitchCore

// MARK: - Shared test doubles

private enum StubError: LocalizedError {
    case failure(String)
    var errorDescription: String? {
        switch self {
        case .failure(let message): return message
        }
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
            ssid: ssid,
            interfaceName: "en0",
            serviceName: "Wi-Fi",
            config: config ?? IPv4Config(mode: .unknown),
            dnsServers: dnsServers,
            searchDomains: searchDomains
        )
    }

    func apply(_ rule: WiFiRule) throws {
        if let applyError { throw StubError.failure(applyError) }
        applyCalls.append(rule)
        switch rule.mode {
        case .dhcp:
            config = IPv4Config(
                mode: .dhcp,
                ipAddress: IPv4Fixtures.dhcp.ipAddress,
                subnetMask: IPv4Fixtures.dhcp.subnetMask,
                router: IPv4Fixtures.dhcp.router
            )
            dnsServers = []
            searchDomains = []
        case .staticIPv4:
            if let staticConfig = rule.staticConfig {
                config = IPv4Config(
                    mode: .manual,
                    ipAddress: staticConfig.ipAddress,
                    subnetMask: staticConfig.subnetMask,
                    router: staticConfig.router
                )
                if let dns = staticConfig.dnsServers { dnsServers = dns }
                if let domains = staticConfig.searchDomains { searchDomains = domains }
            }
        }
    }
}

private enum IPv4Fixtures {
    static let dhcp = IPv4Config(
        mode: .dhcp, ipAddress: "192.168.4.185", subnetMask: "255.255.252.0", router: "192.168.4.1"
    )
    static let manualA = StaticIPv4Config(ipAddress: "192.168.4.185", subnetMask: "255.255.252.0", router: "192.168.4.1")
    static let manualB = StaticIPv4Config(ipAddress: "10.20.30.40", subnetMask: "255.255.255.0", router: "10.20.30.1")

    static func config(_ value: StaticIPv4Config) -> IPv4Config {
        IPv4Config(mode: .manual, ipAddress: value.ipAddress, subnetMask: value.subnetMask, router: value.router)
    }
}

private func makeTempStore() -> (RuleStore, URL) {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("WiFiSwitchTests-\(UUID().uuidString)", isDirectory: true)
    let fileURL = directory.appendingPathComponent("rules.json")
    return (RuleStore(fileURL: fileURL), directory)
}

// MARK: - Validation and parsing

final class IPv4AndRuleValidationTests: SelfTestCase {
    func testOctetsRequireStrictDottedQuad() {
        XCTAssertEqual(IPv4Validator.octets("192.168.4.185"), [192, 168, 4, 185])
        XCTAssertEqual(IPv4Validator.octets("0.0.0.0"), [0, 0, 0, 0])
        for invalid in ["", "192.168.4", "192.168.4.1.2", "192.168.4.256", "192.168.04.1",
                        " 192.168.4.1", "192.168.4.1 ", "192.168.-1.1", "a.b.c.d", "192.168.4.1\n"] {
            XCTAssertNil(IPv4Validator.octets(invalid), "应拒绝 \(invalid.debugDescription)")
        }
    }

    func testSubnetMaskMustBeContiguous() {
        for mask in ["255.255.252.0", "255.255.255.0", "255.255.255.255", "255.0.0.0", "128.0.0.0"] {
            XCTAssertTrue(IPv4Validator.isValidSubnetMask(mask), mask)
        }
        for mask in ["0.0.0.0", "255.0.255.0", "255.255.255.1", "192.168.1.1", "256.0.0.0", "255.255.255"] {
            XCTAssertFalse(IPv4Validator.isValidSubnetMask(mask), mask)
        }
        XCTAssertEqual(IPv4Validator.prefixLength(forMask: "255.255.252.0"), 22)
        XCTAssertNil(IPv4Validator.prefixLength(forMask: "255.0.255.0"))
    }

    func testAddressRoles() {
        XCTAssertTrue(IPv4Validator.isBindableAddress("192.168.4.185"))
        XCTAssertTrue(IPv4Validator.isBindableAddress("10.20.30.40"))
        XCTAssertFalse(IPv4Validator.isBindableAddress("127.0.0.1"))
        XCTAssertFalse(IPv4Validator.isBindableAddress("169.254.8.2"))
        XCTAssertFalse(IPv4Validator.isBindableAddress("224.0.0.1"))
        XCTAssertFalse(IPv4Validator.isBindableAddress("255.255.255.255"))
        XCTAssertTrue(IPv4Validator.isUsableRouter("192.168.4.1"))
        XCTAssertTrue(IPv4Validator.isUsableRouter("169.254.1.1"))
        XCTAssertFalse(IPv4Validator.isUsableRouter("127.0.0.1"))
        XCTAssertFalse(IPv4Validator.isUsableRouter("239.1.1.1"))
    }

    func testRuleValidation() throws {
        let dhcp = WiFiRule(ssid: "Home 5G", mode: .dhcp)
        XCTAssertTrue(dhcp.isValid)
        XCTAssertNoThrow(try RuleValidator.validate(dhcp))

        let staticRule = WiFiRule(ssid: "Office", mode: .staticIPv4, staticConfig: IPv4Fixtures.manualA)
        XCTAssertTrue(staticRule.isValid)
        XCTAssertNoThrow(try RuleValidator.validate(staticRule))

        XCTAssertThrowsError(try RuleValidator.validate(WiFiRule(ssid: "Office", mode: .staticIPv4))) { error in
            XCTAssertEqual(error as? RuleValidationError, .missingStaticConfiguration)
        }
        let badAddress = WiFiRule(
            ssid: "Office", mode: .staticIPv4,
            staticConfig: StaticIPv4Config(ipAddress: "999.1.1.1", subnetMask: "255.255.255.0", router: "1.1.1.1")
        )
        XCTAssertThrowsError(try RuleValidator.validate(badAddress))
        let badMask = WiFiRule(
            ssid: "Office", mode: .staticIPv4,
            staticConfig: StaticIPv4Config(ipAddress: "10.0.0.2", subnetMask: "255.0.255.0", router: "10.0.0.1")
        )
        XCTAssertThrowsError(try RuleValidator.validate(badMask))

        XCTAssertTrue(RuleValidator.isValidSSID("我的 Wi‑Fi"))
        XCTAssertTrue(RuleValidator.isValidSSID(String(repeating: "a", count: 32)))
        XCTAssertFalse(RuleValidator.isValidSSID(""))
        XCTAssertFalse(RuleValidator.isValidSSID(String(repeating: "a", count: 33)))
        XCTAssertFalse(RuleValidator.isValidSSID("line\nbreak"))
        XCTAssertFalse(RuleValidator.isValidSSID("tab\tname"))
        // 32 UTF-8 bytes, not 32 characters.
        XCTAssertTrue(RuleValidator.isValidSSID(String(repeating: "网", count: 10)))
        XCTAssertFalse(RuleValidator.isValidSSID(String(repeating: "网", count: 11)))
    }

    func testDHCPInitDropsAnyStaticConfiguration() {
        let rule = WiFiRule(ssid: "Home", mode: .dhcp, staticConfig: IPv4Fixtures.manualA)
        XCTAssertNil(rule.staticConfig)
        XCTAssertTrue(rule.isValid)
    }

    func testConfigMatching() {
        let dhcpRule = WiFiRule(ssid: "Home", mode: .dhcp)
        XCTAssertTrue(IPv4Fixtures.dhcp.matches(dhcpRule))
        XCTAssertFalse(IPv4Fixtures.config(IPv4Fixtures.manualA).matches(dhcpRule))
        // DHCP matching is based on the mode reported by networksetup, not on address values.
        XCTAssertTrue(IPv4Config(mode: .dhcp).matches(dhcpRule))

        let staticRule = WiFiRule(ssid: "Office", mode: .staticIPv4, staticConfig: IPv4Fixtures.manualA)
        XCTAssertTrue(IPv4Fixtures.config(IPv4Fixtures.manualA).matches(staticRule))
        XCTAssertFalse(IPv4Fixtures.config(IPv4Fixtures.manualB).matches(staticRule))
        XCTAssertFalse(IPv4Config(mode: .dhcp, ipAddress: "192.168.4.185",
                                  subnetMask: "255.255.252.0", router: "192.168.4.1").matches(staticRule))
        XCTAssertFalse(IPv4Fixtures.dhcp.matches(staticRule))
        let partial = IPv4Config(mode: .manual, ipAddress: "192.168.4.185", subnetMask: "255.255.252.0", router: nil)
        XCTAssertFalse(partial.matches(staticRule))
    }

    func testNetworkAddressAndSearchDomainValidation() {
        for good in ["114.114.114.114", "1.1.1.1", "2001:4860:4860::8888", "fe80::1"] {
            XCTAssertTrue(NetworkAddressValidator.isValidIPAddress(good), good)
        }
        for bad in ["", "114.114.114", "999.1.1.1", "dns.example.com", " 8.8.8.8", "8.8.8.8 "] {
            XCTAssertFalse(NetworkAddressValidator.isValidIPAddress(bad), bad)
        }

        for good in ["lan", "corp.example.com", "example-1.local"] {
            XCTAssertTrue(NetworkAddressValidator.isValidSearchDomain(good), good)
        }
        for bad in ["", "bad domain", "bad/domain", "bad\tdomain", String(repeating: "a", count: 254)] {
            XCTAssertFalse(NetworkAddressValidator.isValidSearchDomain(bad), bad)
        }
    }

    func testRuleValidationIncludesDNSServersAndSearchDomains() {
        let validConfig = StaticIPv4Config(
            ipAddress: "192.168.4.185", subnetMask: "255.255.252.0", router: "192.168.4.1",
            dnsServers: ["114.114.114.114", "2001:4860:4860::8888"],
            searchDomains: ["lan", "corp.example.com"]
        )
        XCTAssertTrue(validConfig.isValid)
        XCTAssertNoThrow(try RuleValidator.validate(WiFiRule(ssid: "Office", mode: .staticIPv4, staticConfig: validConfig)))

        let badDNS = StaticIPv4Config(
            ipAddress: "192.168.4.185", subnetMask: "255.255.252.0", router: "192.168.4.1",
            dnsServers: ["not-an-ip"]
        )
        XCTAssertThrowsError(try RuleValidator.validate(WiFiRule(ssid: "Office", mode: .staticIPv4, staticConfig: badDNS))) { error in
            XCTAssertTrue((error as? RuleValidationError)?.errorDescription?.contains("DNS") == true)
        }

        let badDomain = StaticIPv4Config(
            ipAddress: "192.168.4.185", subnetMask: "255.255.252.0", router: "192.168.4.1",
            searchDomains: ["bad domain"]
        )
        XCTAssertThrowsError(try RuleValidator.validate(WiFiRule(ssid: "Office", mode: .staticIPv4, staticConfig: badDomain))) { error in
            XCTAssertTrue((error as? RuleValidationError)?.errorDescription?.contains("搜索域") == true)
        }
    }

    func testConfigMatchingIncludesCapturedDNSAndSearchDomains() {
        let strictConfig = StaticIPv4Config(
            ipAddress: "192.168.4.185", subnetMask: "255.255.252.0", router: "192.168.4.1",
            dnsServers: ["114.114.114.114"], searchDomains: ["lan"]
        )
        let rule = WiFiRule(ssid: "Office", mode: .staticIPv4, staticConfig: strictConfig)
        let live = IPv4Fixtures.config(IPv4Fixtures.manualA)

        XCTAssertFalse(live.matches(rule), "未传入实时 DNS 时应视为不匹配，以便补写 DNS")
        XCTAssertTrue(live.matches(rule, dnsServers: ["114.114.114.114"], searchDomains: ["lan"]))
        XCTAssertTrue(live.matches(rule, dnsServers: [" 114.114.114.114 "], searchDomains: ["LAN"]))
        XCTAssertFalse(live.matches(rule, dnsServers: [], searchDomains: ["lan"]))
        XCTAssertFalse(live.matches(rule, dnsServers: ["8.8.8.8"], searchDomains: ["lan"]))
        XCTAssertFalse(live.matches(rule, dnsServers: ["114.114.114.114"], searchDomains: ["corp.local"]))
        XCTAssertFalse(live.matches(rule, dnsServers: ["114.114.114.114"], searchDomains: []))

        // Rules created before DNS capture remain IPv4-only for matching.
        let legacy = WiFiRule(ssid: "Office", mode: .staticIPv4, staticConfig: IPv4Fixtures.manualA)
        XCTAssertTrue(live.matches(legacy))
    }

    func testSnapshotDecodesLegacyPayloadWithoutDNSFields() throws {
        let json = """
        {"ssid":"Home","interfaceName":"en0","serviceName":"Wi-Fi","config":{"mode":"dhcp","ipAddress":"192.168.4.185","subnetMask":"255.255.252.0","router":"192.168.4.1"}}
        """
        let snapshot = try JSONDecoder().decode(WiFiSnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(snapshot.ssid, "Home")
        XCTAssertEqual(snapshot.config, IPv4Fixtures.dhcp)
        XCTAssertEqual(snapshot.dnsServers, [])
        XCTAssertEqual(snapshot.searchDomains, [])

        let roundTrip = try JSONDecoder().decode(WiFiSnapshot.self, from: JSONEncoder().encode(snapshot))
        XCTAssertEqual(roundTrip, snapshot)
    }
}

final class NetworksetupParserTests: SelfTestCase {
    private let hardwareOutput = """
    Hardware Port: Ethernet
    Device: en1
    Ethernet Address: 00:11:22:33:44:55

    Hardware Port: Wi-Fi
    Device: en0
    Ethernet Address: 00:11:22:33:44:66

    Hardware Port: Thunderbolt Bridge
    Device: bridge0
    Ethernet Address: 00:11:22:33:44:77
    """

    private let standardServiceOrder = """
    An asterisk (*) denotes that a network service is disabled.
    (1) USB 10/100/1000 LAN
    (Hardware Port: USB 10/100/1000 LAN, Device: en5)

    (2) Wi-Fi
    (Hardware Port: Wi-Fi, Device: en0)

    (*) Thunderbolt Bridge
    (Hardware Port: Thunderbolt Bridge, Device: bridge0)
    """

    func testResolvesStandardWiFiService() throws {
        let service = try NetworksetupParser.parseWiFiService(
            hardwarePortsOutput: hardwareOutput, serviceOrderOutput: standardServiceOrder
        )
        XCTAssertEqual(service, WiFiService(interfaceName: "en0", serviceName: "Wi-Fi"))
    }

    func testResolvesRenamedServiceByNameIndependentDeviceMatch() throws {
        let order = """
        (1) Office WLAN
        (Hardware Port: Wi-Fi, Device: en0)

        (2) Ethernet
        (Hardware Port: Ethernet, Device: en1)
        """
        let service = try NetworksetupParser.parseWiFiService(
            hardwarePortsOutput: hardwareOutput, serviceOrderOutput: order
        )
        XCTAssertEqual(service, WiFiService(interfaceName: "en0", serviceName: "Office WLAN"))
    }

    func testResolvesWiFiWhenADifferentDeviceComesFirst() throws {
        let hardware = """
        Hardware Port: Wi-Fi
        Device: en7
        """
        let order = """
        (1) Travel Adapter
        (Hardware Port: USB Ethernet, Device: en0)
        (2) Wi-Fi
        (Hardware Port: Wi-Fi, Device: en7)
        """
        let service = try NetworksetupParser.parseWiFiService(
            hardwarePortsOutput: hardware, serviceOrderOutput: order
        )
        XCTAssertEqual(service, WiFiService(interfaceName: "en7", serviceName: "Wi-Fi"))
    }

    func testMissingWiFiHardwareThrows() {
        XCTAssertThrowsError(try NetworksetupParser.parseWiFiService(
            hardwarePortsOutput: "Hardware Port: Ethernet\nDevice: en1\n",
            serviceOrderOutput: standardServiceOrder
        )) { error in
            XCTAssertEqual(error as? NetworkError, .noWiFiService)
        }
    }

    func testLegacyAirPortServiceName() throws {
        let hardware = "Hardware Port: AirPort\nDevice: en0\n"
        let order = "(1) AirPort\n(Hardware Port: AirPort, Device: en0)\n"
        let service = try NetworksetupParser.parseWiFiService(
            hardwarePortsOutput: hardware, serviceOrderOutput: order
        )
        XCTAssertEqual(service, WiFiService(interfaceName: "en0", serviceName: "AirPort"))
    }

    func testSSIDParsing() {
        XCTAssertEqual(
            NetworksetupParser.parseSSID(fromGetAirportNetworkOutput: "Current Wi-Fi Network: Home 5G\n"),
            "Home 5G"
        )
        XCTAssertEqual(
            NetworksetupParser.parseSSID(fromGetAirportNetworkOutput: "Current AirPort Network: 咖啡馆\n"),
            "咖啡馆"
        )
        XCTAssertNil(NetworksetupParser.parseSSID(fromGetAirportNetworkOutput: "Current Wi-Fi Network: <redacted>\n"))
        XCTAssertNil(NetworksetupParser.parseSSID(fromGetAirportNetworkOutput: "You are not associated with an AirPort network.\n"))
        XCTAssertNil(NetworksetupParser.parseSSID(fromGetAirportNetworkOutput: ""))
        XCTAssertTrue(NetworksetupParser.isNotAssociatedOutput("You are not associated with an AirPort network."))
        XCTAssertFalse(NetworksetupParser.isNotAssociatedOutput("Current Wi-Fi Network: Home"))
    }

    func testDHCPGetInfoParsingIgnoresIPv6() {
        let output = """
        DHCP Configuration
        IP address: 192.168.4.185
        Subnet mask: 255.255.252.0
        Router: 192.168.4.1
        Client ID:
        IPv6 IP address: 2408:8207:1234::1
        IPv6 Router: 2408:8207:1234::ffff
        """
        let config = NetworksetupParser.parseIPv4Config(fromGetInfoOutput: output)
        XCTAssertEqual(config, IPv4Fixtures.dhcp)
    }

    func testManualGetInfoParsingWithIPv6LinesFirst() {
        let output = """
        Manual Configuration
        IPv6 IP address: none
        IPv6 Router: none
        IP address: 10.20.30.40
        Subnet mask: 255.255.255.0
        Router: 10.20.30.1
        """
        let config = NetworksetupParser.parseIPv4Config(fromGetInfoOutput: output)
        XCTAssertEqual(config.mode, .manual)
        XCTAssertEqual(config.ipAddress, "10.20.30.40")
        XCTAssertEqual(config.subnetMask, "255.255.255.0")
        XCTAssertEqual(config.router, "10.20.30.1")
        XCTAssertTrue(config.isValidForStaticBinding)
    }

    func testManualGetInfoWithNoneValues() {
        let config = NetworksetupParser.parseIPv4Config(fromGetInfoOutput: """
        Manual Configuration
        IP address: none
        Subnet mask: none
        Router: none
        """)
        XCTAssertEqual(config, IPv4Config(mode: .manual))
        XCTAssertFalse(config.isValidForStaticBinding)
    }

    func testScutilDNSUsesWiFiInterfaceAndIgnoresMDNSResolvers() {
        let output = """
        DNS configuration

        resolver #1
          search domain[0] : lan
          nameserver[0] : 114.114.114.114
          if_index : 15 (en0)
          flags    : Request A records

        resolver #2
          domain   : local
          options  : mdns
          nameserver[0] : 224.0.0.251
          if_index : 15 (en0)

        resolver #3
          nameserver[0] : 8.8.8.8
          if_index : 9 (en1)

        DNS configuration (for scoped queries)

        resolver #1
          search domain[0] : lan
          nameserver[0] : 114.114.114.114
          if_index : 15 (en0)
        """
        let dns = NetworksetupParser.parseDNSConfiguration(fromScutilDNSOutput: output, interfaceName: "en0")
        XCTAssertEqual(dns.servers, ["114.114.114.114"])
        XCTAssertEqual(dns.searchDomains, ["lan"])
    }

    func testScutilDNSMatchesInterfaceAndFallsBackToFirstUnicastResolver() {
        let output = """
        DNS configuration

        resolver #1
          search domain[0] : corp.local
          nameserver[0] : 10.0.0.1
          if_index : 9 (en1)

        resolver #2
          search domain[0] : lan
          nameserver[0] : 192.168.50.1
          nameserver[1] : 192.168.50.2
          if_index : 15 (en0)
        """
        let wifi = NetworksetupParser.parseDNSConfiguration(fromScutilDNSOutput: output, interfaceName: "en0")
        XCTAssertEqual(wifi.servers, ["192.168.50.1", "192.168.50.2"])
        XCTAssertEqual(wifi.searchDomains, ["lan"])

        let fallback = NetworksetupParser.parseDNSConfiguration(fromScutilDNSOutput: output, interfaceName: nil)
        XCTAssertEqual(fallback.servers, ["10.0.0.1"])
        XCTAssertEqual(fallback.searchDomains, ["corp.local"])

        let noInterface = NetworksetupParser.parseDNSConfiguration(fromScutilDNSOutput: "DNS configuration\n", interfaceName: "en0")
        XCTAssertEqual(noInterface, DNSSettings())
    }
}

// MARK: - Rule store

final class RuleStoreTests: SelfTestCase {
    private var directory: URL!
    private var fileURL: URL!
    private var store: RuleStore!

    func setUp() throws {
        let made = makeTempStore()
        store = made.0
        directory = made.1
        fileURL = made.0.fileURL
    }

    func tearDown() throws {
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    private func date(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: seconds) }

    func testMissingFileLoadsAsEmpty() throws {
        try store.load()
        XCTAssertEqual(store.rules, [])
        XCTAssertNil(store.rule(for: "Home"))
    }

    func testUpsertSortsByUpdatedAtAndRoundTrips() throws {
        try store.load()
        try store.upsert(WiFiRule(ssid: "Home", mode: .dhcp, updatedAt: date(100)))
        try store.upsert(WiFiRule(ssid: "工作室", mode: .staticIPv4,
                                   staticConfig: IPv4Fixtures.manualB, updatedAt: date(200)))
        XCTAssertEqual(store.rules.map(\.ssid), ["工作室", "Home"])

        // Saving an existing SSID replaces its configuration instead of duplicating it.
        try store.upsert(WiFiRule(ssid: "Home", mode: .staticIPv4,
                                   staticConfig: IPv4Fixtures.manualA, updatedAt: date(300)))
        XCTAssertEqual(store.rules.map(\.ssid), ["Home", "工作室"])
        XCTAssertEqual(store.rules.count, 2)
        XCTAssertEqual(store.rule(for: "Home")?.staticConfig, IPv4Fixtures.manualA)

        let reloaded = RuleStore(fileURL: fileURL)
        try reloaded.load()
        XCTAssertEqual(reloaded.rules, store.rules)
        XCTAssertEqual(reloaded.rule(for: "工作室")?.mode, .staticIPv4)
        XCTAssertEqual(reloaded.rule(for: "工作室")?.staticConfig, IPv4Fixtures.manualB)

        let object = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: Data(contentsOf: fileURL)) as? [String: Any]
        )
        XCTAssertEqual(object["version"] as? Int, 1)
    }

    func testSetEnabledRetainsListPositionAndPersists() throws {
        try store.load()
        try store.upsert(WiFiRule(ssid: "A", mode: .dhcp, updatedAt: date(100)))
        try store.upsert(WiFiRule(ssid: "B", mode: .dhcp, updatedAt: date(200)))
        XCTAssertEqual(store.rules.map(\.ssid), ["B", "A"])

        let toggled = try store.setEnabled(false, for: "A", now: date(300))
        XCTAssertFalse(toggled.isEnabled)
        XCTAssertEqual(toggled.updatedAt, date(300))
        XCTAssertEqual(store.rules.map(\.ssid), ["B", "A"])

        // A no-op toggle leaves updatedAt untouched.
        let noop = try store.setEnabled(false, for: "A", now: date(400))
        XCTAssertEqual(noop.updatedAt, date(300))

        let reloaded = RuleStore(fileURL: fileURL)
        try reloaded.load()
        XCTAssertFalse(try XCTUnwrap(reloaded.rule(for: "A")).isEnabled)
        XCTAssertEqual(reloaded.rules.map(\.ssid), ["B", "A"])

        let enabled = try store.setEnabled(true, for: "A", now: date(500))
        XCTAssertTrue(enabled.isEnabled)
        XCTAssertEqual(enabled.mode, .dhcp)
        XCTAssertThrowsError(try store.setEnabled(true, for: "missing")) { error in
            XCTAssertEqual(error as? RuleStoreError, .ruleNotFound("missing"))
        }
    }

    func testRemoveAndRejectInvalidUpdates() throws {
        try store.load()
        try store.upsert(WiFiRule(ssid: "A", mode: .dhcp, updatedAt: date(100)))
        try store.upsert(WiFiRule(ssid: "B", mode: .staticIPv4,
                                   staticConfig: IPv4Fixtures.manualA, updatedAt: date(200)))

        let invalid = WiFiRule(ssid: "A", mode: .staticIPv4) // missing static config
        XCTAssertThrowsError(try store.upsert(invalid))
        XCTAssertEqual(store.rule(for: "A")?.mode, .dhcp)
        XCTAssertEqual(store.rules.count, 2)

        XCTAssertTrue(try store.remove(ssid: "A"))
        XCTAssertFalse(try store.remove(ssid: "A"))
        XCTAssertEqual(store.rules.map(\.ssid), ["B"])

        let reloaded = RuleStore(fileURL: fileURL)
        try reloaded.load()
        XCTAssertEqual(reloaded.rules.map(\.ssid), ["B"])
    }

    func testLoadRejectsUnsupportedVersionAndDuplicates() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try """
        {"version": 2, "rules": []}
        """.write(to: fileURL, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try store.load()) { error in
            XCTAssertEqual(error as? RuleStoreError, .unsupportedVersion(2))
        }

        let duplicateRule: [String: Any] = [
            "ssid": "Home", "mode": "dhcp", "isEnabled": true, "updatedAt": "2026-01-01T00:00:00Z",
        ]
        let duplicateFile: [String: Any] = ["version": 1, "rules": [duplicateRule, duplicateRule]]
        try JSONSerialization.data(withJSONObject: duplicateFile).write(to: fileURL)
        XCTAssertThrowsError(try store.load()) { error in
            XCTAssertEqual(error as? RuleStoreError, .duplicateSSID("Home"))
        }
    }

    func testLegacyStaticRuleWithoutDNSLoadsAndNewFieldsRoundTrip() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try """
        {"version":1,"rules":[{"isEnabled":true,"mode":"static","ssid":"Legacy","staticConfig":{"ipAddress":"192.168.4.185","subnetMask":"255.255.252.0","router":"192.168.4.1"},"updatedAt":"2026-01-01T00:00:00Z"}]}
        """.write(to: fileURL, atomically: true, encoding: .utf8)
        try store.load()

        let legacy = try XCTUnwrap(store.rule(for: "Legacy"))
        XCTAssertEqual(legacy.mode, .staticIPv4)
        XCTAssertEqual(legacy.staticConfig?.ipAddress, "192.168.4.185")
        XCTAssertNil(legacy.staticConfig?.dnsServers)
        XCTAssertNil(legacy.staticConfig?.searchDomains)

        let config = StaticIPv4Config(
            ipAddress: "192.168.4.185", subnetMask: "255.255.252.0", router: "192.168.4.1",
            dnsServers: ["114.114.114.114"], searchDomains: ["lan"]
        )
        try store.upsert(WiFiRule(ssid: "Legacy", mode: .staticIPv4, staticConfig: config, updatedAt: date(200)))

        let reloaded = RuleStore(fileURL: fileURL)
        try reloaded.load()
        XCTAssertEqual(reloaded.rule(for: "Legacy")?.staticConfig, config)
        XCTAssertEqual(reloaded.rule(for: "Legacy")?.staticConfig?.dnsServers, ["114.114.114.114"])
        XCTAssertEqual(reloaded.rule(for: "Legacy")?.staticConfig?.searchDomains, ["lan"])
    }
}
