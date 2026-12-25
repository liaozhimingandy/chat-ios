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

    func devices(server: ServerConfig, accessToken: String) async throws -> [AimDevice] {
        guard let url = server.endpoint("/auth/devices") else { throw AimError.state("服务器地址无效") }
        let response = try await http.send(url: url, method: "GET", bearer: accessToken)
        let list = (response.json?["data"] as? [String: Any])?["devices"] as? [[String: Any]] ?? []
        return list.map { obj in
            AimDevice(
                deviceID: obj["device_id"] as? String ?? "",
                deviceType: obj["device_type"] as? String ?? "",
                deviceName: obj["device_name"] as? String ?? "",
                platform: obj["platform"] as? String ?? "",
                lastActiveAt: obj["last_active_at"] as? String ?? "",
                status: obj["status"] as? String ?? "",
                isCurrent: obj["is_current"] as? Bool ?? false,
                lastLoginAt: obj["last_login_at"] as? String ?? "",
                firstLoginAt: obj["first_login_at"] as? String ?? "",
                osVersion: obj["os_version"] as? String ?? "",
                appVersion: obj["app_version"] as? String ?? ""
            )
        }
    }

    func revokeDevice(server: ServerConfig, accessToken: String, deviceID: String) async throws {
        guard let url = server.endpoint("/auth/devices/\(deviceID)/revoke") else {
            throw AimError.state("服务器地址无效")
        }
        _ = try await http.data(url: url, body: [:], bearer: accessToken)
    }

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

    func logoutAll(server: ServerConfig, accessToken: String) async throws -> Int {
        guard let url = server.endpoint("/auth/logout-all") else { throw AimError.state("服务器地址无效") }
        let data = try await http.data(url: url, body: [:], bearer: accessToken)
        return data["revoked_sessions"] as? Int ?? 0
    }

    func scanQr(server: ServerConfig, accessToken: String, qrContent: String) async throws -> QrLoginTarget {
        guard let url = server.endpoint("/auth/qr/scan") else { throw AimError.state("服务器地址无效") }
        let data = try await http.data(url: url,
                                       body: ["qr_code": qrContent, "ticket": qrContent],
                                       bearer: accessToken)
        return QrLoginTarget(
            qrLoginID: data["qr_login_id"] as? String ?? "",
            status: data["status"] as? String ?? "",
            deviceType: data["device_type"] as? String ?? "",
            deviceName: data["device_name"] as? String ?? "",
            platform: data["platform"] as? String ?? "",
            osVersion: data["os_version"] as? String ?? "",
            appVersion: data["app_version"] as? String ?? "",
            requestedAt: data["created_at"] as? String ?? "",
            expiresIn: (data["expires_in"] as? NSNumber)?.int64Value ?? 0
        )
    }

    func confirmQr(server: ServerConfig, accessToken: String, qrLoginID: String, approve: Bool) async throws -> String {
        guard let url = server.endpoint("/auth/qr/confirm") else { throw AimError.state("服务器地址无效") }
        let data = try await http.data(url: url,
                                       body: ["qr_login_id": qrLoginID, "action": approve ? "approve" : "reject"],
                                       bearer: accessToken)
        return data["status"] as? String ?? ""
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
