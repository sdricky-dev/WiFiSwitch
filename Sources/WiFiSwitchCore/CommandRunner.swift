import Foundation

public struct CommandResult: Equatable, Sendable {
    public let standardOutput: String
    public let standardError: String
    public let terminationStatus: Int32

    public init(standardOutput: String, standardError: String, terminationStatus: Int32) {
        self.standardOutput = standardOutput
        self.standardError = standardError
        self.terminationStatus = terminationStatus
    }

    public var combinedOutput: String {
        [standardOutput, standardError]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n")
    }
}

public enum CommandRunnerError: LocalizedError, Equatable {
    case launchFailed(executable: String, reason: String)

    public var errorDescription: String? {
        switch self {
        case .launchFailed(let executable, let reason):
            return "无法启动 \(executable)：\(reason)"
        }
    }
}

/// Abstracts process execution so the helper's logic can be exercised without changing
/// the real network configuration in tests.
public protocol CommandRunning: Sendable {
    func run(executable: String, arguments: [String]) throws -> CommandResult
}

public struct ProcessCommandRunner: CommandRunning, Sendable {
    public init() {}

    public func run(executable: String, arguments: [String]) throws -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            throw CommandRunnerError.launchFailed(executable: executable, reason: error.localizedDescription)
        }

        // networksetup writes only a handful of bytes, so reading both pipes to EOF before
        // waiting cannot fill a pipe buffer and deadlock.
        let outputData = outputPipe.fileHandleForReading.readDataToEndOfFile()
        let errorData = errorPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        return CommandResult(
            standardOutput: String(decoding: outputData, as: UTF8.self),
            standardError: String(decoding: errorData, as: UTF8.self),
            terminationStatus: process.terminationStatus
        )
    }
}
