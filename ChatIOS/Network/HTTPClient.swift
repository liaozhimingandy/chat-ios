import Foundation

/// AIM Server 的统一响应信封：`{errCode, errMsg, errDlt, data}`。
struct APIEnvelope: Decodable {
    let errCode: Int
    let errMsg: String
    let errDlt: String
    let data: JSONValue?
}

/// 轻量 HTTP 客户端。只做三件事：拼请求、统一解析信封、把错误翻译成 `AimError`。
///
/// 说明：
/// - 每个请求都带 `operationID` 头，AIM Server 的全局中间件要求 POST 必须携带；
/// - 不做任何 TLS 降级；默认与生产代理均要求 HTTPS/WSS，HTTPS 校验信任系统 CA 与内置根证书；
/// - 审计/日志不打印 token 与请求体敏感字段。
final class HTTPClient: @unchecked Sendable {
    private let session: URLSession

    init(timeout: TimeInterval = 30) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout + 15
        config.waitsForConnectivity = false
        config.httpAdditionalHeaders = ["Accept": "application/json"]
        session = URLSession(configuration: config, delegate: AimServerTrustDelegate.shared, delegateQueue: nil)
    }

    struct RawResponse {
        var statusCode: Int
        var body: Data
        var json: [String: Any]?
    }

    func send(url: URL,
              method: String = "POST",
              body: [String: Any]? = nil,
              bearer: String? = nil,
              extraHeaders: [String: String] = [:]) async throws -> RawResponse {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue(UUID().uuidString, forHTTPHeaderField: "operationID")
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        if let bearer, !bearer.isEmpty {
            request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
            // 部分网关/中间件只认 token 头，与 Android 端行为保持一致（白名单路由不受影响）。
            request.setValue(bearer, forHTTPHeaderField: "token")
        }
        for (k, v) in extraHeaders { request.setValue(v, forHTTPHeaderField: k) }
        if method != "GET", let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        do {
            let (data, response) = try await session.data(for: request)
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            guard (200..<300).contains(status) else {
                let snippet = String(data: data.prefix(200), encoding: .utf8) ?? ""
                throw AimError(kind: .network,
                               message: "服务返回 HTTP \(status)：\(snippet)",
                               retryable: status >= 500)
            }
            return RawResponse(statusCode: status, body: data, json: json)
        } catch let error as AimError {
            throw error
        } catch let error as URLError {
            throw AimError.network(Self.describe(error), retryable: true)
        } catch {
            throw AimError.network("网络异常：\(error.localizedDescription)", retryable: true)
        }
    }

    /// 下载二进制资源（贴纸原图/缩略图）。签名 URL 本身已带访问控制，可不传 bearer。
    func download(url: URL, bearer: String? = nil) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(UUID().uuidString, forHTTPHeaderField: "operationID")
        if let bearer, !bearer.isEmpty {
            request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
            request.setValue(bearer, forHTTPHeaderField: "token")
        }
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(status) else {
                throw AimError(kind: .network, message: "资源下载失败 HTTP \(status)", retryable: status >= 500)
            }
            return data
        } catch let error as AimError {
            throw error
        } catch let error as URLError {
            throw AimError.network(Self.describe(error), retryable: true)
        } catch {
            throw AimError.network("网络异常：\(error.localizedDescription)", retryable: true)
        }
    }

    /// 发送并解开信封，返回 `data` 对象（没有 data 时返回空字典）。
    func data(url: URL,
              method: String = "POST",
              body: [String: Any]? = nil,
              bearer: String? = nil) async throws -> [String: Any] {
        let response = try await send(url: url, method: method, body: body, bearer: bearer)
        guard let json = response.json else {
            throw AimError(kind: .decode, message: "服务返回非 JSON 内容")
        }
        let code = (json["errCode"] as? Int) ?? 0
        if code != 0 {
            let msg = (json["errMsg"] as? String) ?? ""
            let detail = (json["errDlt"] as? String) ?? ""
            throw AimError(code: code, kind: Self.kind(for: code), message: Self.friendly(msg: msg, detail: detail))
        }
        return (json["data"] as? [String: Any]) ?? [:]
    }

    private static func kind(for code: Int) -> AimError.Kind {
        switch code {
        case 1501, 1502, 1505, 1506, 1507, 401: return .auth
        case 1001: return .state
        default: return .sdk
        }
    }

    /// 把服务端 errDlt 里的技术细节翻译成可执行的中文提示（不进 UI 原始 JSON）。
    static func friendly(msg: String, detail: String) -> String {
        let d = detail.lowercased()
        if d.contains("qr login state transition rejected") {
            return "二维码已失效或已被处理，请在网页端刷新二维码后重新扫描"
        }
        if d.contains("qr login not found or expired") {
            return "二维码已过期，请在网页端刷新后重新扫描"
        }
        if d.contains("qr login is not owned") {
            return "该二维码不是由当前账号扫描的，请重新扫描"
        }
        if d.contains("header must have token") {
            return "登录状态校验失败，请稍后重试"
        }
        if d.contains("invalid body") {
            return "登录请求参数异常，请重试"
        }
        if detail.isEmpty { return msg.isEmpty ? "请求失败" : msg }
        if msg.isEmpty || d.contains("argserror") || msg.contains("参数错误") { return detail }
        return msg
    }

    static func describe(_ error: URLError) -> String {
        switch error.code {
        case .notConnectedToInternet: return "网络未连接，请检查网络后重试"
        case .timedOut: return "请求超时，请稍后重试"
        case .cannotFindHost, .cannotConnectToHost: return "无法连接服务器，请检查服务地址或网络"
        case .secureConnectionFailed, .serverCertificateUntrusted:
            return "安全连接校验失败（证书不受信任）"
        default: return "网络异常：\(error.localizedDescription)"
        }
    }
}
