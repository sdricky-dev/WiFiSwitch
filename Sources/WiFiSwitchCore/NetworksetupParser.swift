import Foundation

public struct WiFiService: Equatable, Sendable {
    public let interfaceName: String
    public let serviceName: String

    public init(interfaceName: String, serviceName: String) {
        self.interfaceName = interfaceName
        self.serviceName = serviceName
    }
}

public struct DNSSettings: Equatable, Sendable {
    public var servers: [String]
    public var searchDomains: [String]

    public init(servers: [String] = [], searchDomains: [String] = []) {
        self.servers = servers
        self.searchDomains = searchDomains
    }
}

public enum NetworksetupParser {
    /// Resolves the BSD interface (e.g. en0) and the service name (e.g. Wi-Fi) from two
    /// `networksetup` listings. Device matching takes priority so renamed services still work.
    public static func parseWiFiService(
        hardwarePortsOutput: String,
        serviceOrderOutput: String
    ) throws -> WiFiService {
        var currentPort: String?
        var device: String?

        for rawLine in hardwarePortsOutput.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("Hardware Port: ") {
                currentPort = String(line.dropFirst("Hardware Port: ".count)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("Device: "), let port = currentPort, isWiFiPortName(port) {
                let value = String(line.dropFirst("Device: ".count)).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty {
                    device = value
                    break
                }
            }
        }

        guard let device else { throw NetworkError.noWiFiService }

        var pendingName: String?
        var fallbackName: String?
        var matchedName: String?

        for rawLine in serviceOrderOutput.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if let name = parseServiceOrderHeader(line) {
                pendingName = name
                continue
            }
            guard let name = pendingName, line.hasPrefix("(Hardware Port:") else { continue }
            pendingName = nil

            if line.contains("Device: \(device))") {
                matchedName = name
                break
            }
            if fallbackName == nil {
                let lower = line.lowercased()
                if lower.contains("hardware port: wi-fi,")
                    || lower.contains("hardware port: airport,")
                    || lower.contains("hardware port: wlan,") {
                    fallbackName = name
                }
            }
        }

        let name = matchedName ?? fallbackName ?? "Wi-Fi"
        return WiFiService(interfaceName: device, serviceName: name)
    }

    private static func isWiFiPortName(_ port: String) -> Bool {
        let lower = port.lowercased()
        return lower.contains("wi-fi") || lower.contains("airport") || lower.contains("wlan")
    }

    /// Parses lines such as "(1) Wi-Fi" or "(2) USB 10/100/1000 LAN".
    /// Disabled services ("(*) Name") are ignored.
    private static func parseServiceOrderHeader(_ line: String) -> String? {
        guard line.hasPrefix("("), let close = line.firstIndex(of: ")") else { return nil }
        let number = line[line.index(after: line.startIndex)..<close]
        guard !number.isEmpty, number.allSatisfy({ $0.isNumber }) else { return nil }
        let remainder = line[line.index(after: close)...]
        guard remainder.first == " " else { return nil }
        let name = remainder.dropFirst().trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : String(name)
    }

    /// Parses `networksetup -getairportnetwork <device>`. Returns nil when the Mac is not
    /// associated with a network, or when macOS redacted the name.
    public static func parseSSID(fromGetAirportNetworkOutput output: String) -> String? {
        let prefixes = ["current wi-fi network:", "current airport network:"]
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = line.lowercased()
            for prefix in prefixes where lower.hasPrefix(prefix) {
                let value = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
                if value.isEmpty || value.lowercased() == "<redacted>" { return nil }
                return value
            }
        }
        return nil
    }

    public static func isNotAssociatedOutput(_ output: String) -> Bool {
        let lower = output.lowercased()
        return lower.contains("not associated")
            || lower.contains("not connected to")
            || lower.contains("not a wi-fi network")
    }

    /// Parses the IPv4 portion of `networksetup -getinfo <service>`. IPv6 fields are ignored.
    public static func parseIPv4Config(fromGetInfoOutput output: String) -> IPv4Config {
        var mode: IPv4Mode = .unknown
        var fields: [String: String] = [:]

        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let lower = line.lowercased()
            if lower.hasPrefix("dhcp configuration") {
                mode = .dhcp
                continue
            }
            if lower.hasPrefix("manual configuration") {
                mode = .manual
                continue
            }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty, value.lowercased() != "none", fields[key] == nil else { continue }
            fields[key] = value
        }

        let ip = fields["ip address"] ?? fields["ipv4 ip address"]
        let mask = fields["subnet mask"] ?? fields["ipv4 subnet mask"]
        let router = fields["router"] ?? fields["ipv4 router"]
        return IPv4Config(mode: mode, ipAddress: ip, subnetMask: mask, router: router)
    }

    /// Parses the effective resolvers from `scutil --dns`.
    ///
    /// `networksetup -getdnsservers` only reports manually configured DNS; DNS learned from
    /// DHCP (the normal case before switching to a fixed IP) is invisible there. The system
    /// resolver configuration is the reliable source for both cases. Prefer the resolver
    /// blocks belonging to the Wi‑Fi interface, falling back to the first unicast resolver
    /// when the interface is unknown.
    public static func parseDNSConfiguration(
        fromScutilDNSOutput output: String,
        interfaceName: String? = nil
    ) -> DNSSettings {
        var firstSection = output
        if let scoped = output.range(of: "DNS configuration (for scoped queries)") {
            firstSection = String(output[..<scoped.lowerBound])
        }

        struct Block {
            var servers: [String] = []
            var searchDomains: [String] = []
            var interfaceIndex: String?
            var isMulticastDNS = false
        }

        var blocks: [Block] = []
        var current: Block?
        for rawLine in firstSection.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("resolver #") {
                if let current { blocks.append(current) }
                current = Block()
                continue
            }
            guard current != nil else { continue }

            if line.hasPrefix("nameserver[") {
                if let value = valueAfterColon(line), !value.isEmpty {
                    current!.servers.append(value)
                }
            } else if line.hasPrefix("search domain[") {
                if let value = valueAfterColon(line), !value.isEmpty {
                    current!.searchDomains.append(value)
                }
            } else if line.hasPrefix("if_index") {
                current!.interfaceIndex = valueAfterColon(line)
            } else if line.hasPrefix("options"), line.lowercased().contains("mdns") {
                current!.isMulticastDNS = true
            }
        }
        if let current { blocks.append(current) }

        var selected: [Block] = []
        if let interfaceName, !interfaceName.isEmpty {
            selected = blocks.filter {
                $0.interfaceIndex?.contains("(\(interfaceName))") == true && !$0.isMulticastDNS
            }
        }
        if selected.isEmpty {
            if let first = blocks.first(where: { !$0.servers.isEmpty && !$0.isMulticastDNS }) {
                selected = [first]
            }
        }

        var servers: [String] = []
        var searchDomains: [String] = []
        for block in selected {
            for server in block.servers where NetworkAddressValidator.isValidIPAddress(server) {
                if !servers.contains(server) { servers.append(server) }
            }
            for domain in block.searchDomains where NetworkAddressValidator.isValidSearchDomain(domain) {
                if !searchDomains.contains(domain) { searchDomains.append(domain) }
            }
        }
        return DNSSettings(servers: servers, searchDomains: searchDomains)
    }

    private static func valueAfterColon(_ line: String) -> String? {
        guard let colon = line.firstIndex(of: ":") else { return nil }
        let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }
}
