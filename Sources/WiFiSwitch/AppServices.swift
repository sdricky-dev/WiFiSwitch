import Foundation
import WiFiSwitchCore

enum HelperClientError: LocalizedError {
    case unavailable(String)
    case reply(String)
    case invalidResponse(String)
    case timedOut

    var errorDescription: String? {
        switch self {
        case .unavailable(let reason):
            if reason.isEmpty { return "后台助手未运行或无法连接。" }
            return "后台助手未运行或无法连接（\(reason)）。"
        case .reply(let message):
            return message
        case .invalidResponse(let message):
            return message
        case .timedOut:
            return "后台助手响应超时，请稍后重试或重新安装助手。"
        }
    }
}

/// A short-lived NSXPCConnection per request. Connections are cheap relative to Wi-Fi I/O,
/// and creating one per request means a crashed/reinstalled daemon never leaves a stale
/// connection cached in the menu bar app.
final class HelperXPCClient: @unchecked Sendable {
    func send(_ request: HelperRequest, timeout: TimeInterval = 8) async throws -> HelperResponse {
        let payload = try HelperCodec.encode(request)
        let connection = NSXPCConnection(machServiceName: WiFiSwitchInfo.helperMachServiceName, options: [])
        connection.remoteObjectInterface = NSXPCInterface(with: WiFiSwitchHelperXPC.self)
        let box = XPCConnectionBox(connection)

        return try await withCheckedThrowingContinuation { continuation in
            let gate = ReplyGate(continuation)
            connection.resume()

            guard let proxy = connection.remoteObjectProxyWithErrorHandler({ error in
                if gate.fail(HelperXPCClient.mapConnectionError(error)) {
                    box.invalidate()
                }
            }) as? WiFiSwitchHelperXPC else {
                _ = gate.fail(HelperClientError.invalidResponse("无法创建与后台助手的通信通道。"))
                box.invalidate()
                return
            }

            proxy.handleRequest(payload) { responseData, errorMessage in
                defer { box.invalidate() }
                if let errorMessage {
                    _ = gate.fail(HelperClientError.reply(errorMessage))
                } else if let responseData {
                    do {
                        let response = try HelperCodec.decode(HelperResponse.self, from: responseData)
                        gate.succeed(response)
                    } catch {
                        _ = gate.fail(HelperClientError.invalidResponse("后台助手响应无法解析：\(error.localizedDescription)"))
                    }
                } else {
                    _ = gate.fail(HelperClientError.invalidResponse("后台助手返回了空响应。"))
                }
            }

            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                if gate.fail(HelperClientError.timedOut) {
                    box.invalidate()
                }
            }
        }
    }

    private static func mapConnectionError(_ error: Error) -> HelperClientError {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain && [4097, 4098, 4099].contains(nsError.code) {
            return .unavailable("XPC \(nsError.code)")
        }
        return .unavailable(nsError.localizedDescription)
    }
}

/// NSXPCConnection is not Sendable. The box lets the timeout closure invalidate the
/// connection without capturing the connection itself in a @Sendable closure.
private final class XPCConnectionBox: @unchecked Sendable {
    private let connection: NSXPCConnection

    init(_ connection: NSXPCConnection) {
        self.connection = connection
    }

    func invalidate() {
        connection.invalidate()
    }
}

/// Guarantees a checked continuation is resumed at most once when reply, error handler, and
/// timeout race each other.
private final class ReplyGate<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    func succeed(_ value: T) {
        finish(.success(value))
    }

    @discardableResult
    func fail(_ error: Error) -> Bool {
        finish(.failure(error))
    }

    @discardableResult
    private func finish(_ result: Result<T, Error>) -> Bool {
        lock.lock()
        guard let continuation else {
            lock.unlock()
            return false
        }
        self.continuation = nil
        lock.unlock()
        continuation.resume(with: result)
        return true
    }
}
