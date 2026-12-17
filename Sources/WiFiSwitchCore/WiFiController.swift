import Foundation

public enum NetworkError: LocalizedError, Equatable {
    case noWiFiService
    case commandFailed(tool: String, status: Int32, message: String)
    case invalidRule(String)

    public var errorDescription: String? {
        switch self {
        case .noWiFiService:
            return "找不到可用的 Wi‑Fi 网络服务。"
        case .commandFailed(let tool, let status, let message):
            let detail = message.isEmpty ? "退出状态 \(status)" : message
            return "系统命令 \(tool) 执行失败：\(detail)"
        case .invalidRule(let ssid):
            return "规则「\(ssid)」的配置无效。"
        }
    }
}

public protocol WiFiControlling: AnyObject {
    func currentSSID() throws -> String?
    func snapshot() throws -> WiFiSnapshot
    func apply(_ rule: WiFiRule) throws
}

/// The single privileged network mutator. It only changes IPv4, DNS servers and DNS search
/// domains of the auto-detected Wi-Fi service; other network services are never touched.
public final class NetworksetupWiFiController: WiFiControlling, @unchecked Sendable {
    public static let defaultNetworksetupPath = "/usr/sbin/networksetup"
    public static let defaultScutilPath = "/usr/sbin/scutil"

    public let runner: CommandRunning
    public let networksetupPath: String
    public let scutilPath: String

    private let lock = NSLock()
    private var cachedService: WiFiService?

    public init(
        runner: CommandRunning = ProcessCommandRunner(),
        networksetupPath: String = NetworksetupWiFiController.defaultNetworksetupPath,
        scutilPath: String = NetworksetupWiFiController.defaultScutilPath
    ) {
        self.runner = runner
        self.networksetupPath = networksetupPath
        self.scutilPath = scutilPath
    }

    public func currentSSID() throws -> String? {
        let service = try resolveService()
        return try readSSID(for: service)
    }

    public func snapshot() throws -> WiFiSnapshot {
        let service = try resolveService()
        let ssid = try readSSID(for: service)
        let output = try runChecked(["-getinfo", service.serviceName])
        let config = NetworksetupParser.parseIPv4Config(fromGetInfoOutput: output)
        let dns = readDNSSettings(interfaceName: service.interfaceName)
        return WiFiSnapshot(
            ssid: ssid,
            interfaceName: service.interfaceName,
            serviceName: service.serviceName,
            config: config,
            dnsServers: dns.servers,
            searchDomains: dns.searchDomains
        )
    }

    public func apply(_ rule: WiFiRule) throws {
        guard rule.isValid else { throw NetworkError.invalidRule(rule.ssid) }
        let service = try resolveService()

        switch rule.mode {
        case .dhcp:
            _ = try runChecked(["-setdhcp", service.serviceName])
            // A previous fixed-IP rule may have installed manual DNS/search domains. Let
            // DHCP supply them again instead of leaving another network's resolvers behind.
            _ = try runChecked(["-setdnsservers", service.serviceName, "Empty"])
            _ = try runChecked(["-setsearchdomains", service.serviceName, "Empty"])
        case .staticIPv4:
            guard let config = rule.staticConfig, config.isValid else {
                throw NetworkError.invalidRule(rule.ssid)
            }
            _ = try runChecked([
                "-setmanual", service.serviceName,
                config.ipAddress, config.subnetMask, config.router,
            ])
            if let dnsServers = config.dnsServers {
                let values = dnsServers.isEmpty ? ["Empty"] : dnsServers
                _ = try runChecked(["-setdnsservers", service.serviceName] + values)
            }
            if let searchDomains = config.searchDomains {
                let values = searchDomains.isEmpty ? ["Empty"] : searchDomains
                _ = try runChecked(["-setsearchdomains", service.serviceName] + values)
            }
        }
    }

    // MARK: - Private

    private func resolveService() throws -> WiFiService {
        lock.lock()
        defer { lock.unlock() }
        if let cachedService { return cachedService }

        let hardwareOutput = try runChecked(["-listallhardwareports"])
        let orderOutput = try runChecked(["-listnetworkserviceorder"])
        let service = try NetworksetupParser.parseWiFiService(
            hardwarePortsOutput: hardwareOutput,
            serviceOrderOutput: orderOutput
        )
        cachedService = service
        return service
    }

    private func readSSID(for service: WiFiService) throws -> String? {
        let result: CommandResult
        do {
            result = try runner.run(
                executable: networksetupPath,
                arguments: ["-getairportnetwork", service.interfaceName]
            )
        } catch {
            throw NetworkError.commandFailed(
                tool: "networksetup", status: -1, message: error.localizedDescription
            )
        }

        let text = result.combinedOutput
        if let ssid = NetworksetupParser.parseSSID(fromGetAirportNetworkOutput: text) {
            return ssid
        }
        if NetworksetupParser.isNotAssociatedOutput(text) || result.terminationStatus == 0 {
            return nil
        }
        throw NetworkError.commandFailed(
            tool: "networksetup", status: result.terminationStatus, message: Self.message(from: result)
        )
    }

    private func runChecked(_ arguments: [String]) throws -> String {
        let result: CommandResult
        do {
            result = try runner.run(executable: networksetupPath, arguments: arguments)
        } catch {
            throw NetworkError.commandFailed(
                tool: "networksetup", status: -1, message: error.localizedDescription
            )
        }
        guard result.terminationStatus == 0 else {
            throw NetworkError.commandFailed(
                tool: "networksetup", status: result.terminationStatus, message: Self.message(from: result)
            )
        }
        return result.standardOutput
    }

    /// `networksetup -getdnsservers` only knows manually configured servers. Effective DNS
    /// (including the DHCP-provided servers that are lost by `-setmanual`) comes from
    /// `scutil --dns`. Failure to read it must not make the whole snapshot unavailable.
    private func readDNSSettings(interfaceName: String) -> DNSSettings {
        guard let result = try? runner.run(executable: scutilPath, arguments: ["--dns"]),
              result.terminationStatus == 0 else {
            return DNSSettings()
        }
        return NetworksetupParser.parseDNSConfiguration(
            fromScutilDNSOutput: result.standardOutput,
            interfaceName: interfaceName
        )
    }

    private static func message(from result: CommandResult) -> String {
        let text = [result.standardError, result.standardOutput]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        return text ?? "退出状态 \(result.terminationStatus)"
    }
}
