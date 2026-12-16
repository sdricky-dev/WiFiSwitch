import Foundation

/// The Objective-C XPC protocol exposed by the privileged helper.
@objc public protocol WiFiSwitchHelperXPC {
    /// Request and response payloads are JSON-encoded `HelperRequest` / `HelperResponse`.
    func handleRequest(_ requestData: Data, withReply reply: @escaping (Data?, String?) -> Void)
}
