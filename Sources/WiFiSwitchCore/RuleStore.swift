import Foundation

public enum RuleStoreError: LocalizedError, Equatable {
    case unsupportedVersion(Int)
    case duplicateSSID(String)
    case ruleNotFound(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedVersion(let version):
            return "规则文件版本 \(version) 不受支持。"
        case .duplicateSSID(let ssid):
            return "规则文件中存在重复的 Wi‑Fi「\(ssid)」。"
        case .ruleNotFound(let ssid):
            return "未找到「\(ssid)」的规则。"
        }
    }
}

private struct RuleFile: Codable {
    var version: Int
    var rules: [WiFiRule]
}

/// File-backed rule storage. Every mutation is validated and atomically persisted before it
/// becomes visible in memory. A failed write leaves the previous rules untouched.
public final class RuleStore {
    public let fileURL: URL
    public private(set) var rules: [WiFiRule] = []

    private let fileManager: FileManager

    public init(
        fileURL: URL = URL(fileURLWithPath: WiFiSwitchInfo.rulesFilePath),
        fileManager: FileManager = .default
    ) {
        self.fileURL = fileURL
        self.fileManager = fileManager
    }

    public func load() throws {
        guard fileManager.fileExists(atPath: fileURL.path) else {
            rules = []
            return
        }
        let data = try Data(contentsOf: fileURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let file = try decoder.decode(RuleFile.self, from: data)
        guard file.version == 1 else { throw RuleStoreError.unsupportedVersion(file.version) }

        var seen = Set<String>()
        for rule in file.rules {
            try RuleValidator.validate(rule)
            guard seen.insert(rule.ssid).inserted else {
                throw RuleStoreError.duplicateSSID(rule.ssid)
            }
        }
        // Preserve the stored order. The file is written in display order, and toggling a
        // rule keeps its position; re-sorting by updatedAt here would make the list jump on
        // the next launch even though the toggle itself stayed in place.
        rules = file.rules
    }

    public func rule(for ssid: String) -> WiFiRule? {
        rules.first { $0.ssid == ssid }
    }

    /// Adds a new rule or replaces the existing rule with the same SSID.
    @discardableResult
    public func upsert(_ rule: WiFiRule) throws -> WiFiRule {
        try RuleValidator.validate(rule)
        var newRules = rules.filter { $0.ssid != rule.ssid }
        newRules.append(rule)
        newRules.sort(by: Self.newestFirst)
        try persist(newRules)
        rules = newRules
        return rule
    }

    /// Enables or disables a rule without changing its stored configuration.
    /// The existing list position is retained while toggling.
    @discardableResult
    public func setEnabled(_ enabled: Bool, for ssid: String, now: Date = Date()) throws -> WiFiRule {
        guard let index = rules.firstIndex(where: { $0.ssid == ssid }) else {
            throw RuleStoreError.ruleNotFound(ssid)
        }
        var updated = rules[index]
        guard updated.isEnabled != enabled else { return updated }
        updated.isEnabled = enabled
        updated.updatedAt = now

        var newRules = rules
        newRules[index] = updated
        try persist(newRules)
        rules = newRules
        return updated
    }

    /// Returns true if a rule existed. The network configuration is never modified here.
    @discardableResult
    public func remove(ssid: String) throws -> Bool {
        let newRules = rules.filter { $0.ssid != ssid }
        guard newRules.count != rules.count else { return false }
        try persist(newRules)
        rules = newRules
        return true
    }

    private func persist(_ newRules: [WiFiRule]) throws {
        let directory = fileURL.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(RuleFile(version: 1, rules: newRules))
        try data.write(to: fileURL, options: .atomic)
    }

    private static func newestFirst(_ lhs: WiFiRule, _ rhs: WiFiRule) -> Bool {
        if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
        return lhs.ssid < rhs.ssid
    }
}
