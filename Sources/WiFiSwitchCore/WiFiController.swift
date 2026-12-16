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

/// The single privileged network mutator. It only runs IPv4 `networksetup` operations on
/// the auto-detected Wi-Fi service; DNS and other network services are never touched.
public final class NetworksetupWiFiController: WiFiControlling, @unchecked Sendable {
    public static let defaultNetworksetupPath = "/usr/sbin/networksetup"

    public let runner: CommandRunning
    public let networksetupPath: String

    private let lock = NSLock()
    private var cachedService: WiFiService?

    public init(
        runner: CommandRunning = ProcessCommandRunner(),
        networksetupPath: String = NetworksetupWiFiController.defaultNetworksetupPath
    ) {
        self.runner = runner
        self.networksetupPath = networksetupPath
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
        return WiFiSnapshot(
            ssid: ssid,
            interfaceName: service.interfaceName,
            serviceName: service.serviceName,
            config: config
        )
    }

    public func apply(_ rule: WiFiRule) throws {
        guard rule.isValid else { throw NetworkError.invalidRule(rule.ssid) }
        let service = try resolveService()

        switch rule.mode {
        case .dhcp:
            _ = try runChecked(["-setdhcp", service.serviceName])
        case .staticIPv4:
            guard let config = rule.staticConfig, config.isValid else {
                throw NetworkError.invalidRule(rule.ssid)
            }
            _ = try runChecked([
                "-setmanual", service.serviceName,
                config.ipAddress, config.subnetMask, config.router,
            ])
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

    private static func message(from result: CommandResult) -> String {
        let text = [result.standardError, result.standardOutput]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        return text ?? "退出状态 \(result.terminationStatus)"
    }
}
