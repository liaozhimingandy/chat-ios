import Foundation

/// AIM 认证中心（AIM Server `/auth` 系列接口）。
///
/// 职责边界：
/// - Logto 只证明“这个人是谁”；
/// - AIM Server 用 Logto Token 换取 **AIM Access/Refresh Token**，并完成账户身份映射；
/// - 客户端之后只用 AIM Token 与 SDK 交互，不再依赖 Logto Token 做业务判断。
struct AuthAPI {
    let http: HTTPClient

    init(http: HTTPClient = HTTPClient()) {
        self.http = http
    }

    func exchangeLogto(server: ServerConfig, logtoAccessToken: String, device: [String: String]) async throws -> AimTokens {
        guard let url = server.endpoint("/auth/logto/exchange") else {
            throw AimError.state("服务器地址无效")
        }
        let data = try await http.data(url: url, body: device, bearer: logtoAccessToken)
        return Self.tokens(from: data)
    }

    func refresh(server: ServerConfig, refreshToken: String, deviceID: String) async throws -> AimTokens {
        guard let url = server.endpoint("/auth/token/refresh") else {
            throw AimError.state("服务器地址无效")
        }
        let data = try await http.data(url: url, body: ["refresh_token": refreshToken, "device_id": deviceID])
        return Self.tokens(from: data)
    }

    // 设备列表 / 剔除设备 / 下线全部设备 / 扫码校验与确认
    // 已经下沉到 SDK（`auth.devices` 等），端上不再直连 `/auth/*`，避免两端各写一份请求与错误码处理。
    // 本文件只保留「还没有 AIM Token 之前」的凭据流程（exchange / refresh）与头像上传。

    /// 上传头像（`/object/avatar_upload`）：服务端把对象写成 `group_name=avatar` 并永久保留。
    ///
    /// 图片以 base64 放在 JSON 里（裁剪后 640px 方形 JPEG 通常 30~120KB），
    /// 省掉客户端实现 multipart 直传 S3 的复杂度；服务端限制 2MB 并校验文件头。
    func uploadAvatar(server: ServerConfig,
                      accessToken: String,
                      imageData: Data,
                      contentType: String = "image/jpeg") async throws -> String {
        guard let url = server.endpoint("/object/avatar_upload") else {
            throw AimError.state("服务器地址无效")
        }
        let data = try await http.data(url: url,
                                       body: ["contentType": contentType,
                                              "data": imageData.base64EncodedString()],
                                       bearer: accessToken)
        let objectURL = data["url"] as? String ?? ""
        guard !objectURL.isEmpty else {
            throw AimError.state("头像上传结果缺少 URL")
        }
        return objectURL
    }

    static func tokens(from data: [String: Any]) -> AimTokens {
        AimTokens(
            userID: data["user_id"] as? String ?? "",
            deviceID: data["device_id"] as? String ?? "",
            accessToken: data["access_token"] as? String ?? "",
            refreshToken: data["refresh_token"] as? String ?? "",
            expiresIn: (data["expires_in"] as? NSNumber)?.int64Value ?? 0,
            refreshExpiresIn: (data["refresh_expires_in"] as? NSNumber)?.int64Value ?? 0
        )
    }
}

/// Token Broker：开发/联调用的 issue-token 服务（`/api/login`、`/api/register`）。
///
/// 正式产品走账户中心（Logto）→ `/auth/logto/exchange`；Broker 只在 Debug 包暴露。
struct TokenBrokerAPI {
    let http: HTTPClient

    init(http: HTTPClient = HTTPClient()) {
        self.http = http
    }

    func login(server: ServerConfig, userID: String, nickname: String) async throws -> (token: String, user: AimUser) {
        try await post(server: server, path: "/api/login",
                       body: ["userID": userID, "nickname": nickname], fallbackUserID: userID)
    }

    func register(server: ServerConfig, userID: String, nickname: String, faceURL: String = "") async throws -> (token: String, user: AimUser) {
        try await post(server: server, path: "/api/register",
                       body: ["userID": userID, "nickname": nickname, "faceURL": faceURL], fallbackUserID: userID)
    }

    private func post(server: ServerConfig, path: String, body: [String: Any], fallbackUserID: String) async throws -> (String, AimUser) {
        guard let url = server.endpoint(path) else { throw AimError.state("服务器地址无效") }
        let data = try await http.data(url: url, body: body)
        let token = data["token"] as? String ?? ""
        guard !token.isEmpty else { throw AimError.auth("Token Broker 未返回 token") }
        let user = data["user"] as? [String: Any]
        return (token, AimUser(
            userID: user?["userID"] as? String ?? fallbackUserID,
            nickname: user?["nickname"] as? String ?? (body["nickname"] as? String ?? ""),
            faceURL: user?["faceURL"] as? String ?? ""
        ))
    }
}
