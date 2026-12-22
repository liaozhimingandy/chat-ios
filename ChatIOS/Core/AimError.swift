import Foundation

/// 应用统一错误。`code == 0` 表示非业务错误（网络、解码等），`kind` 用于分支判断。
///
/// 与 Android `AimError` 的语义保持一致：
/// - AUTH：需要重新登录，调用方必须让用户回到登录页；
/// - NETWORK：可重试，不要清掉本地登录态；
/// - STATE：本地状态不满足（未登录、SDK 未链接等）；
/// - SDK：由 AIM SDK 返回的业务错误，code 透传 Go 侧错误码。
struct AimError: LocalizedError, Equatable {
    enum Kind: String {
        case auth
        case network
        case decode
        case state
        case sdk
        case unsupported
        case cancelled
        case unknown
    }

    let code: Int
    let kind: Kind
    let message: String
    let retryable: Bool

    init(code: Int = 0, kind: Kind = .unknown, message: String, retryable: Bool = false) {
        self.code = code
        self.kind = kind
        self.message = message
        self.retryable = retryable
    }

    var errorDescription: String? { message }

    static func auth(_ message: String) -> AimError { AimError(kind: .auth, message: message) }
    static func network(_ message: String, retryable: Bool = true) -> AimError {
        AimError(kind: .network, message: message, retryable: retryable)
    }
    static func state(_ message: String) -> AimError { AimError(kind: .state, message: message) }
    static func closed(_ message: String) -> AimError { AimError(kind: .unsupported, message: message) }
    static let cancelled = AimError(kind: .cancelled, message: "操作已取消")

    var isAuthFailure: Bool {
        if kind == .auth { return true }
        // AIM Server / msggateway 的登录态错误码：1501/1502/1505/1506/1507
        return [1501, 1502, 1505, 1506, 1507].contains(code)
    }

    var isTransient: Bool {
        kind == .network || retryable
    }

    /// 面向用户的文案（不把内部 JSON / 英文栈信息直接抛给用户）。
    var displayMessage: String {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "操作失败，请稍后重试" }
        if trimmed.contains("{") || trimmed.contains("\"code\"") {
            return "服务返回异常，请稍后重试"
        }
        return trimmed
    }
}

extension Error {
    var asAimError: AimError {
        if let e = self as? AimError { return e }
        let ns = self as NSError
        if ns.domain == NSURLErrorDomain {
            return .network("网络异常：\(ns.localizedDescription)")
        }
        return AimError(kind: .unknown, message: ns.localizedDescription)
    }
}
