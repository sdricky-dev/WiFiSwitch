import Foundation
import IOKit
import IOKit.pwr_mgt
import SystemConfiguration
import WiFiSwitchCore

func helperLog(_ message: String) {
    let formatter = ISO8601DateFormatter()
    let line = "[\(formatter.string(from: Date()))] [wifiswitch-helper] \(message)\n"
    if let data = line.data(using: .utf8) {
        try? FileHandle.standardError.write(contentsOf: data)
    }
}

/// One serial utility queue owns all rule state. Both the polling timer and incoming XPC
/// requests are routed through it; the power-notification port uses the same queue.
final class HelperRuntime: NSObject, NSXPCListenerDelegate {
    private let service: HelperService
    private let queue = DispatchQueue(label: "com.wifiswitch.helper.runtime", qos: .utility)

    private var listener: NSXPCListener?
    private var timer: DispatchSourceTimer?
    private var signalSources: [DispatchSourceSignal] = []

    private var rootPowerPort: io_connect_t = 0
    private var notifier: io_object_t = 0
    private var notificationPort: IONotificationPortRef?
    private var isShuttingDown = false

    init(service: HelperService) {
        self.service = service
    }

    func start() {
        ignoreTerminationSignals()
        registerForPowerNotifications()

        let listener = NSXPCListener(machServiceName: WiFiSwitchInfo.helperMachServiceName)
        listener.delegate = self
        self.listener = listener
        listener.resume()

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 2, repeating: 2.0, leeway: .milliseconds(300))
        timer.setEventHandler { [weak self] in
            self?.runTick(reason: "timer")
        }
        timer.resume()
        self.timer = timer

        queue.async { [weak self] in
            guard let self else { return }
            helperLog("wifiswitch-helper \(WiFiSwitchInfo.version) 已启动，监听 \(WiFiSwitchInfo.helperMachServiceName)。")
            self.runTick(reason: "startup")
        }
    }

    // MARK: - Timer

    private func runTick(reason: String) {
        let outcome = service.tick()
        switch outcome {
        case .applied(let record):
            helperLog("[\(reason)] 已应用 \(record.ssid) 的规则：\(record.detail)")
        case .failed(let message):
            helperLog("[\(reason)] \(message)")
        case .notDue, .noSSID, .noRule, .ruleDisabled, .unchanged, .notConnected:
            break
        }
    }

    // MARK: - XPC

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        let euid = newConnection.effectiveUserIdentifier
        guard euid == 0 || euid == HelperRuntime.consoleUserUID() else {
            helperLog("拒绝来自 uid \(euid) 的 XPC 连接。")
            return false
        }

        newConnection.exportedInterface = NSXPCInterface(with: WiFiSwitchHelperXPC.self)
        newConnection.exportedObject = XPCRequestHandler(service: service, queue: queue)
        newConnection.resume()
        return true
    }

    /// The GUI app runs as the logged-in console user and is the only unprivileged caller
    /// allowed to talk to the root helper. root itself is allowed for diagnostics.
    private static func consoleUserUID() -> uid_t? {
        var uid: uid_t = 0
        guard let name = SCDynamicStoreCopyConsoleUser(nil, &uid, nil) else {
            return nil
        }
        let username = name as String
        guard !username.isEmpty, username != "loginwindow", username != "_mbsetupuser" else {
            return nil
        }
        return uid
    }

    // MARK: - System power notifications

    private func registerForPowerNotifications() {
        let callback: IOServiceInterestCallback = { refCon, _, messageType, messageArgument in
            guard let refCon else { return }
            let runtime = Unmanaged<HelperRuntime>.fromOpaque(refCon).takeUnretainedValue()
            runtime.handlePowerMessage(
                messageType: messageType,
                notificationID: Int(bitPattern: messageArgument)
            )
        }

        var port: IONotificationPortRef?
        var notifyObject: io_object_t = 0
        let rootPort = IORegisterForSystemPower(
            Unmanaged.passUnretained(self).toOpaque(),
            &port,
            callback,
            &notifyObject
        )
        guard rootPort != 0, let port else {
            helperLog("无法注册系统电源通知；唤醒后将依赖下一次 Wi‑Fi 变化或助手重启来复查规则。")
            return
        }

        rootPowerPort = rootPort
        notifier = notifyObject
        notificationPort = port
        IONotificationPortSetDispatchQueue(port, queue)
    }

    private func handlePowerMessage(messageType: UInt32, notificationID: Int) {
        switch Int(messageType) {
        // These macros are not imported into Swift, so use their expanded values from
        // IOKit's IOMessage.h (iokit_common_msg(0x...) == 0xe0000000 | message).
        case HelperRuntime.canSystemSleep:
            IOAllowPowerChange(rootPowerPort, notificationID)
        case HelperRuntime.systemWillSleep:
            // Acknowledge promptly so sleep is not delayed, then forget the old association.
            IOAllowPowerChange(rootPowerPort, notificationID)
            service.resetObservation()
        case HelperRuntime.systemHasPoweredOn:
            // Wake completion: network interfaces usually need a moment to reassociate. The
            // reset forces the next ticks (timer or user request) to treat the SSID as new.
            helperLog("系统已唤醒，重新观察 Wi‑Fi。")
            service.resetObservation()
            runTick(reason: "wake")
        default:
            break
        }
    }

    private static let canSystemSleep: Int = 0xE0000270
    private static let systemWillSleep: Int = 0xE0000280
    private static let systemHasPoweredOn: Int = 0xE0000300

    // MARK: - Signals

    private func ignoreTerminationSignals() {
        let signals: [Int32] = [SIGTERM, SIGINT, SIGHUP]
        for code in signals {
            signal(code, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: code, queue: queue)
            source.setEventHandler { [weak self] in
                self?.shutDown(signalCode: code)
            }
            source.resume()
            signalSources.append(source)
        }
    }

    private func shutDown(signalCode: Int32) {
        guard !isShuttingDown else { return }
        isShuttingDown = true
        helperLog("收到信号 \(signalCode)，正在退出。")
        timer?.cancel()
        timer = nil
        listener?.invalidate()
        listener = nil
        if rootPowerPort != 0 {
            IODeregisterForSystemPower(&notifier)
            IOServiceClose(rootPowerPort)
            rootPowerPort = 0
        }
        if let notificationPort {
            IONotificationPortSetDispatchQueue(notificationPort, nil)
            IONotificationPortDestroy(notificationPort)
            self.notificationPort = nil
        }
        exit(0)
    }
}

/// Bridges one accepted NSXPCConnection to the serial queue that owns HelperService.
final class XPCRequestHandler: NSObject, WiFiSwitchHelperXPC {
    private let service: HelperService
    private let queue: DispatchQueue

    init(service: HelperService, queue: DispatchQueue) {
        self.service = service
        self.queue = queue
    }

    func handleRequest(_ requestData: Data, withReply reply: @escaping (Data?, String?) -> Void) {
        queue.async { [service] in
            let response: HelperResponse
            do {
                let request = try HelperCodec.decode(HelperRequest.self, from: requestData)
                response = service.handle(request)
            } catch {
                response = HelperResponse(ok: false, error: "请求无法解析：\(error.localizedDescription)")
            }

            do {
                reply(try HelperCodec.encode(response), nil)
            } catch {
                reply(nil, "响应编码失败：\(error.localizedDescription)")
            }
        }
    }
}
