import Foundation

// MARK: - IPv4 validation

public enum IPv4Validator {
    /// Parses a dotted-quad IPv4 string. Leading zeros (ambiguous octal notation) are rejected.
    public static func octets(_ value: String) -> [UInt8]? {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }

        var result: [UInt8] = []
        result.reserveCapacity(4)
        for part in parts {
            guard !part.isEmpty, part.count <= 3 else { return nil }
            guard part.unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }) else { return nil }
            if part.count > 1 && part.first == "0" { return nil }
            guard let number = Int(part), (0...255).contains(number) else { return nil }
            result.append(UInt8(number))
        }
        return result
    }

    public static func isValid(_ value: String) -> Bool {
        octets(value) != nil
    }

    /// A subnet mask must consist of consecutive leading one bits followed by only zero bits.
    public static func isValidSubnetMask(_ value: String) -> Bool {
        guard let octets = octets(value) else { return false }
        let mask = octets.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        guard mask != 0 else { return false }
        let inverted = ~mask
        return (inverted & (inverted &+ 1)) == 0
    }

    /// An address that can sensibly be assigned to this Mac as its IPv4 address.
    public static func isBindableAddress(_ value: String) -> Bool {
        guard let octets = octets(value) else { return false }
        // 0.0.0.0/8, loopback, multicast/reserved, and link-local (APIPA) are not usable bindings.
        if octets[0] == 0 || octets[0] == 127 || octets[0] >= 224 { return false }
        if octets[0] == 169 && octets[1] == 254 { return false }
        return true
    }

    /// Router addresses may be private, public, CGNAT, or link-local, but never loopback/multicast.
    public static func isUsableRouter(_ value: String) -> Bool {
        guard let octets = octets(value) else { return false }
        if octets[0] == 0 || octets[0] == 127 || octets[0] >= 224 { return false }
        return true
    }

    public static func prefixLength(forMask value: String) -> Int? {
        guard isValidSubnetMask(value), let octets = octets(value) else { return nil }
        let mask = octets.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        return mask.nonzeroBitCount
    }
}

// MARK: - Rule data

public enum RuleMode: String, Codable, CaseIterable, Sendable {
    case dhcp
    case staticIPv4 = "static"

    public var title: String {
        switch self {
        case .dhcp: return "自动获取 IP（DHCP）"
        case .staticIPv4: return "固定当前 IP"
        }
    }

    public var compactTitle: String {
        switch self {
        case .dhcp: return "DHCP"
        case .staticIPv4: return "固定 IP"
        }
    }

    public var detail: String {
        switch self {
        case .dhcp:
            return "每次连上这个 Wi‑Fi 时，自动切回 DHCP，由路由器重新分配地址。"
        case .staticIPv4:
            return "保存当前获取到的 IPv4、子网掩码和路由器，下次连上时恢复为手动配置。"
        }
    }

    public var symbolName: String {
        switch self {
        case .dhcp: return "arrow.triangle.2.circlepath"
        case .staticIPv4: return "pin.fill"
        }
    }
}

public struct StaticIPv4Config: Codable, Equatable, Hashable, Sendable {
    public var ipAddress: String
    public var subnetMask: String
    public var router: String

    public init(ipAddress: String, subnetMask: String, router: String) {
        self.ipAddress = ipAddress
        self.subnetMask = subnetMask
        self.router = router
    }

    public var isValid: Bool {
        IPv4Validator.isBindableAddress(ipAddress)
            && IPv4Validator.isValidSubnetMask(subnetMask)
            && IPv4Validator.isUsableRouter(router)
    }
}

public struct WiFiRule: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var ssid: String
    public var mode: RuleMode
    /// Required when `mode == .staticIPv4`; always nil for `.dhcp`.
    public var staticConfig: StaticIPv4Config?
    public var isEnabled: Bool
    public var updatedAt: Date

    public var id: String { ssid }

    public init(
        ssid: String,
        mode: RuleMode,
        staticConfig: StaticIPv4Config? = nil,
        isEnabled: Bool = true,
        updatedAt: Date = Date()
    ) {
        self.ssid = ssid
        self.mode = mode
        self.staticConfig = mode == .staticIPv4 ? staticConfig : nil
        self.isEnabled = isEnabled
        self.updatedAt = updatedAt
    }

    public var isValid: Bool {
        guard RuleValidator.isValidSSID(ssid) else { return false }
        switch mode {
        case .dhcp:
            return staticConfig == nil
        case .staticIPv4:
            return staticConfig?.isValid == true
        }
    }
}

public enum RuleValidationError: LocalizedError, Equatable {
    case invalidSSID(String)
    case missingStaticConfiguration
    case unexpectedStaticConfigurationForDHCP
    case invalidStaticConfiguration(String)

    public var errorDescription: String? {
        switch self {
        case .invalidSSID(let ssid):
            return "Wi‑Fi 名称「\(ssid)」无效：名称需为 1–32 字节，且不能包含控制字符。"
        case .missingStaticConfiguration:
            return "固定 IP 规则缺少 IPv4 地址、子网掩码或路由器。"
        case .unexpectedStaticConfigurationForDHCP:
            return "DHCP 规则不应携带固定 IP 配置。"
        case .invalidStaticConfiguration(let detail):
            return "固定 IP 配置无效：\(detail)"
        }
    }
}

public enum RuleValidator {
    public static func isValidSSID(_ ssid: String) -> Bool {
        guard !ssid.isEmpty, ssid.utf8.count <= 32 else { return false }
        return !ssid.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
    }

    public static func validate(_ rule: WiFiRule) throws {
        guard isValidSSID(rule.ssid) else { throw RuleValidationError.invalidSSID(rule.ssid) }
        switch rule.mode {
        case .dhcp:
            if rule.staticConfig != nil { throw RuleValidationError.unexpectedStaticConfigurationForDHCP }
        case .staticIPv4:
            guard let config = rule.staticConfig else { throw RuleValidationError.missingStaticConfiguration }
            if !IPv4Validator.isBindableAddress(config.ipAddress) {
                throw RuleValidationError.invalidStaticConfiguration("IPv4 地址「\(config.ipAddress)」不可用")
            }
            if !IPv4Validator.isValidSubnetMask(config.subnetMask) {
                throw RuleValidationError.invalidStaticConfiguration("子网掩码「\(config.subnetMask)」不是连续的掩码")
            }
            if !IPv4Validator.isUsableRouter(config.router) {
                throw RuleValidationError.invalidStaticConfiguration("路由器地址「\(config.router)」不可用")
            }
        }
    }
}

// MARK: - Snapshot of the live Wi-Fi connection

public enum IPv4Mode: String, Codable, Equatable, Sendable {
    case dhcp
    case manual
    case unknown
}

public struct IPv4Config: Codable, Equatable, Sendable {
    public var mode: IPv4Mode
    public var ipAddress: String?
    public var subnetMask: String?
    public var router: String?

    public init(mode: IPv4Mode, ipAddress: String? = nil, subnetMask: String? = nil, router: String? = nil) {
        self.mode = mode
        self.ipAddress = ipAddress
        self.subnetMask = subnetMask
        self.router = router
    }

    public var modeTitle: String {
        switch mode {
        case .dhcp: return "自动获取 IP（DHCP）"
        case .manual: return "固定 IP"
        case .unknown: return "IP 配置未识别"
        }
    }

    public var isValidForStaticBinding: Bool {
        guard let ipAddress, let subnetMask, let router else { return false }
        return StaticIPv4Config(ipAddress: ipAddress, subnetMask: subnetMask, router: router).isValid
    }

    public func matches(_ rule: WiFiRule) -> Bool {
        switch rule.mode {
        case .dhcp:
            return mode == .dhcp
        case .staticIPv4:
            guard mode == .manual, let expected = rule.staticConfig else { return false }
            return ipAddress == expected.ipAddress
                && subnetMask == expected.subnetMask
                && router == expected.router
        }
    }
}

public struct WiFiSnapshot: Codable, Equatable, Sendable {
    public var ssid: String?
    public var interfaceName: String
    public var serviceName: String
    public var config: IPv4Config?

    public init(ssid: String?, interfaceName: String, serviceName: String, config: IPv4Config?) {
        self.ssid = ssid
        self.interfaceName = interfaceName
        self.serviceName = serviceName
        self.config = config
    }
}

public struct LastApplication: Codable, Equatable, Sendable {
    public var ssid: String
    public var mode: RuleMode
    public var appliedAt: Date
    public var detail: String

    public init(ssid: String, mode: RuleMode, appliedAt: Date, detail: String) {
        self.ssid = ssid
        self.mode = mode
        self.appliedAt = appliedAt
        self.detail = detail
    }
}

// MARK: - Helper status and XPC envelopes

public struct HelperStatus: Codable, Equatable, Sendable {
    public var version: String
    public var snapshot: WiFiSnapshot?
    public var snapshotError: String?
    public var rules: [WiFiRule]
    public var lastApplication: LastApplication?
    public var lastError: String?

    public init(
        version: String,
        snapshot: WiFiSnapshot?,
        snapshotError: String? = nil,
        rules: [WiFiRule],
        lastApplication: LastApplication? = nil,
        lastError: String? = nil
    ) {
        self.version = version
        self.snapshot = snapshot
        self.snapshotError = snapshotError
        self.rules = rules
        self.lastApplication = lastApplication
        self.lastError = lastError
    }
}

public enum HelperAction: String, Codable, Sendable {
    case status
    case saveCurrent
    case saveManual
    case setEnabled
    case delete
    /// The menu bar app reports the SSID it read with Location Services permission. macOS hides
    /// the SSID from command-line tools on recent releases, so the helper cannot read it alone.
    case reportSSID
}

public struct HelperRequest: Codable, Equatable, Sendable {
    public var action: HelperAction
    public var ssid: String?
    public var mode: RuleMode?
    public var enabled: Bool?
    /// Used by `.saveManual` when the new rule uses a static IPv4 configuration.
    public var staticConfig: StaticIPv4Config?

    public init(
        action: HelperAction,
        ssid: String? = nil,
        mode: RuleMode? = nil,
        enabled: Bool? = nil,
        staticConfig: StaticIPv4Config? = nil
    ) {
        self.action = action
        self.ssid = ssid
        self.mode = mode
        self.enabled = enabled
        self.staticConfig = staticConfig
    }
}

public struct HelperResponse: Codable, Equatable, Sendable {
    public var ok: Bool
    public var message: String?
    public var error: String?
    public var status: HelperStatus?

    public init(ok: Bool, message: String? = nil, error: String? = nil, status: HelperStatus? = nil) {
        self.ok = ok
        self.message = message
        self.error = error
        self.status = status
    }
}
