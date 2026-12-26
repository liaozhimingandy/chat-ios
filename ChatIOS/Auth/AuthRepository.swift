import AuthenticationServices
import Foundation

/// 认证状态机。
enum AuthPhase: Equatable {
    case booting
    case signedOut
    case connecting
    case signedIn
}

/// 应用目录约定（全部小写，便于与 Android 端对照排查）。
enum AppPaths {
    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// AIM SDK 数据目录：SDK 内部会按 `aim/accounts/<LocalAccountID>/` 继续隔离账号数据。
    static var sdkDataDir: URL { documents.appendingPathComponent("aim", isDirectory: true) }

    /// 本机 App 侧缓存（通话记录、临时媒体等），同样按账号隔离。
    static func localAccountDir(_ localAccountID: String) -> URL {
        let dir = documents
            .appendingPathComponent("aim-local", isDirectory: true)
            .appendingPathComponent(localAccountID.lowercased(), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var tempMediaDir: URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("aim-media", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

/// 账号与登录态仓库。所有登录方式最终都收敛到「拿到 AIM Token → 打开 SDK → SDK 登录」。
@MainActor
final class AuthRepository: ObservableObject {
    @Published private(set) var phase: AuthPhase = .booting
    @Published private(set) var session: AccountSession?
    @Published private(set) var savedAccounts: [AccountSession] = []
    @Published var errorMessage: String?
    @Published private(set) var accountCenterProfile: LogtoProfile?
    /// Token 快过期/被踢下线时给 UI 的提示（不阻塞使用）。
    @Published var notice: String?

    let backend: AIMBackend
    let deviceIdentity: DeviceIdentity
    private let store = SessionStore()
    private let authAPI: AuthAPI
    private let brokerAPI: TokenBrokerAPI
    private let logto = LogtoAuthClient()
    private var settings: AppSettings

    private var refreshTask: Task<Void, Never>?

    init(settings: AppSettings, backend: AIMBackend = SDKAvailability.makeBackend()) {
        self.settings = settings
        self.backend = backend
        self.deviceIdentity = DeviceIdentity.load()
        self.authAPI = AuthAPI()
        self.brokerAPI = TokenBrokerAPI()
    }

    // MARK: - 启动

    func bootstrap() async {
        phase = .booting
        savedAccounts = store.sessions()
        guard let candidate = store.defaultSession() else {
            phase = .signedOut
            return
        }
        do {
            let ready = try await prepareSession(candidate)
            try await openSDK(with: ready)
            session = ready
            phase = .signedIn
            startTokenRefreshLoop()
        } catch {
            // 自动恢复失败不阻塞用户：停留在登录页，保留已保存账号供手动切换。
            errorMessage = error.asAimError.displayMessage
            phase = .signedOut
        }
    }

    // MARK: - 登录

    func signInWithAccountCenter(anchor: @escaping () -> ASPresentationAnchor) async {
        guard settings.server.apiURL != nil else {
            errorMessage = "服务器地址无效，请先在设置里检查"
            return
        }
        phase = .connecting
        errorMessage = nil
        do {
            let logtoToken = try await logto.signIn(presentationAnchor: anchor)
            accountCenterProfile = await logto.fetchProfile()
            let device = DeviceInfoProvider.shared.describe(identity: deviceIdentity, appVersion: AppConfig.versionDisplay)
            let tokens = try await authAPI.exchangeLogto(server: settings.server, logtoAccessToken: logtoToken, device: device)
            guard !tokens.accessToken.isEmpty, !tokens.userID.isEmpty else {
                throw AimError.auth("AIM Server 未返回有效登录凭证")
            }
            let candidate = AccountSession(
                userID: tokens.userID,
                localAccountID: "",
                token: tokens.accessToken,
                refreshToken: tokens.refreshToken,
                deviceID: tokens.deviceID.isEmpty ? deviceIdentity.deviceID : tokens.deviceID,
                nickname: accountCenterProfile?.nickname ?? "",
                faceURL: accountCenterProfile?.avatarURL ?? "",
                expiresAtMs: Self.expiry(of: tokens.accessToken, fallbackSeconds: tokens.expiresIn),
                lastLoginAtMs: Self.nowMs(),
                fromAccountCenter: true
            )
            try await finishLogin(candidate)
        } catch {
            let aim = error.asAimError
            if aim.kind != .cancelled { errorMessage = aim.displayMessage }
            phase = session == nil ? .signedOut : .signedIn
        }
    }

    /// Debug：直接粘贴 AIM Token 登录（联调用，Release 包不展示入口）。
    func signInWithToken(_ rawToken: String, nickname: String = "") async {
        let token = JWT.normalize(rawToken)
        guard !token.isEmpty else {
            errorMessage = "Token 不能为空"
            return
        }
        let userID = JWT.userID(token)
        guard !userID.isEmpty else {
            errorMessage = "Token 里没有 userID，请确认粘贴的是 AIM Token"
            return
        }
        phase = .connecting
        errorMessage = nil
        do {
            let candidate = AccountSession(
                userID: userID,
                localAccountID: "",
                token: token,
                deviceID: deviceIdentity.deviceID,
                nickname: nickname,
                expiresAtMs: JWT.expiresAt(token),
                lastLoginAtMs: Self.nowMs()
            )
            try await finishLogin(candidate)
        } catch {
            errorMessage = error.asAimError.displayMessage
            phase = session == nil ? .signedOut : .signedIn
        }
    }

    /// Debug：Token Broker 登录（本地开发环境的 issue-token 服务）。
    func signInWithBroker(userID: String, nickname: String) async {
        let trimmed = userID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "请输入 userID"
            return
        }
        phase = .connecting
        errorMessage = nil
        do {
            let result = try await brokerAPI.login(server: settings.server, userID: trimmed,
                                                   nickname: nickname.isEmpty ? trimmed : nickname)
            let candidate = AccountSession(
                userID: JWT.userID(result.token).isEmpty ? result.user.userID : JWT.userID(result.token),
                localAccountID: "",
                token: JWT.normalize(result.token),
                deviceID: deviceIdentity.deviceID,
                nickname: result.user.nickname,
                faceURL: result.user.faceURL,
                expiresAtMs: JWT.expiresAt(result.token),
                lastLoginAtMs: Self.nowMs()
            )
            try await finishLogin(candidate)
        } catch {
            errorMessage = error.asAimError.displayMessage
            phase = session == nil ? .signedOut : .signedIn
        }
    }

    private func finishLogin(_ candidate: AccountSession) async throws {
        let ready = try await prepareSession(candidate)
        try await openSDK(with: ready)
        store.upsert(ready, makeActive: true)
        store.setLastHomeUser(ready.userID)
        session = ready
        savedAccounts = store.sessions()
        phase = .signedIn
        errorMessage = nil
        startTokenRefreshLoop()
    }

    /// 保证 Token 可用（快过期时先刷新），并补齐本地账号 UUID。
    private func prepareSession(_ input: AccountSession) async throws -> AccountSession {
        var candidate = input
        if candidate.localAccountID.isEmpty {
            candidate.localAccountID = store.session(userID: candidate.userID)?.localAccountID
                ?? SessionStore.newLocalAccountID()
        }
        if candidate.isExpiringSoon || JWT.normalize(candidate.token).isEmpty {
            guard !candidate.refreshToken.isEmpty else {
                if candidate.isExpired { throw AimError.auth("登录已过期，请重新登录") }
                return candidate
            }
            do {
                let refreshed = try await authAPI.refresh(server: settings.server,
                                                          refreshToken: candidate.refreshToken,
                                                          deviceID: deviceIdentity.deviceID)
                guard !refreshed.accessToken.isEmpty else {
                    throw AimError.auth("刷新登录凭证失败，请重新登录")
                }
                candidate.token = refreshed.accessToken
                if !refreshed.refreshToken.isEmpty { candidate.refreshToken = refreshed.refreshToken }
                candidate.expiresAtMs = Self.expiry(of: refreshed.accessToken, fallbackSeconds: refreshed.expiresIn)
                if !refreshed.userID.isEmpty { candidate.userID = refreshed.userID }
            } catch let error as AimError where error.isAuthFailure {
                throw AimError.auth("登录已过期，请重新登录")
            }
        }
        return candidate
    }

    private func openSDK(with session: AccountSession) async throws {
        let claimsPlatform = JWT.platformID(session.token)
        let platformID = claimsPlatform > 0 ? Int32(claimsPlatform) : AppConfig.defaultIOSPlatformID
        do {
            try await backend.open(server: settings.server,
                                   deviceID: deviceIdentity.deviceID,
                                   platformID: platformID,
                                   dataDir: AppPaths.sdkDataDir)
            try await backend.login(userID: session.userID, token: session.token)
        } catch {
            let aim = error.asAimError
            if aim.code == 1502 || aim.message.contains("platform") {
                throw AimError(code: aim.code, kind: .auth,
                               message: "登录凭据的平台标识与 iOS 不一致（platformID=\(platformID)），请联系服务端确认签发平台")
            }
            throw aim
        }
    }

    // MARK: - Token 维护

    private func startTokenRefreshLoop() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 60 * 1_000_000_000)
                guard let self else { return }
                await self.refreshIfNeeded()
            }
        }
    }

    /// 主动续期：剩余有效期不足 2 分钟时刷新。
    func refreshIfNeeded() async {
        guard var current = session else { return }
        let deadline = current.expiresAtMs
        let threshold = Int64(Date().timeIntervalSince1970 * 1000) + 120_000
        guard deadline > 0, deadline <= threshold else { return }
        guard !current.refreshToken.isEmpty else { return }
        do {
            let refreshed = try await authAPI.refresh(server: settings.server,
                                                      refreshToken: current.refreshToken,
                                                      deviceID: deviceIdentity.deviceID)
            guard !refreshed.accessToken.isEmpty else { return }
            current.token = refreshed.accessToken
            if !refreshed.refreshToken.isEmpty { current.refreshToken = refreshed.refreshToken }
            current.expiresAtMs = Self.expiry(of: refreshed.accessToken, fallbackSeconds: refreshed.expiresIn)
            store.upsert(current, makeActive: true)
            try? await backend.setToken(current.token, expiresAtMs: current.expiresAtMs)
            session = current
        } catch {
            // 刷新失败不立即踢下线：SDK 有自己的重连逻辑，等真正的鉴权失败再处理。
            notice = "登录凭证续期失败，稍后会自动重试"
        }
    }

    /// SDK 报鉴权失败时调用：清理当前会话并回到登录页。
    func handleAuthFailure(_ message: String) {
        guard let current = session else { return }
        store.remove(userID: current.userID)
        savedAccounts = store.sessions()
        session = nil
        errorMessage = message
        phase = .signedOut
    }

    // MARK: - 账号切换与退出

    func logout(removeLocalData: Bool = false) async {
        guard let current = session else {
            phase = .signedOut
            return
        }
        refreshTask?.cancel()
        try? await backend.logout()
        await backend.close()
        if current.fromAccountCenter { logto.signOut() }
        store.remove(userID: current.userID)
        if removeLocalData {
            let dir = AppPaths.localAccountDir(current.localAccountID)
            try? FileManager.default.removeItem(at: dir)
        }
        session = nil
        savedAccounts = store.sessions()
        errorMessage = nil
        if let next = store.defaultSession() {
            await switchTo(userID: next.userID)
        } else {
            phase = .signedOut
        }
    }

    func switchTo(userID: String) async {
        guard let target = store.session(userID: userID) else { return }
        phase = .connecting
        do {
            let ready = try await prepareSession(target)
            try await openSDK(with: ready)
            store.upsert(ready, makeActive: true)
            store.setLastHomeUser(ready.userID)
            session = ready
            savedAccounts = store.sessions()
            phase = .signedIn
            startTokenRefreshLoop()
        } catch {
            errorMessage = error.asAimError.displayMessage
            phase = session == nil ? .signedOut : .signedIn
        }
    }

    func forgetAccount(_ userID: String) async {
        let wasActive = session?.userID == userID
        store.remove(userID: userID)
        savedAccounts = store.sessions()
        if wasActive {
            await backend.close()
            session = nil
            if let next = store.defaultSession() {
                await switchTo(userID: next.userID)
            } else {
                phase = .signedOut
            }
        }
    }

    // MARK: - 设备管理 / 二维码

    /// 上传头像图片，返回可直接写入个人资料的 URL。
    ///
    /// 与消息媒体上传分开：头像由服务端代理写入 `group_name=avatar` 分组，永久保留，
    /// 不会在聊天媒体的按天清理里被删掉。
    func uploadAvatar(imageData: Data, contentType: String = "image/jpeg") async throws -> String {
        guard let token = session?.token else { throw AimError.auth("尚未登录") }
        return try await authAPI.uploadAvatar(server: settings.server,
                                              accessToken: token,
                                              imageData: imageData,
                                              contentType: contentType)
    }

    // MARK: - 账户中心（设备 / 扫码）
    //
    // 这里只做「取当前登录态 + 转调 SDK」，/auth 的请求拼装、Bearer 头、错误码映射
    // 全部在 SDK Core 里（与 Android 同一套实现），端上不再各写一份 HTTP。

    func devices() async throws -> [AimDevice] {
        guard session != nil else { throw AimError.auth("尚未登录") }
        return try await backend.devices()
    }

    func revokeDevice(_ deviceID: String) async throws {
        guard session != nil else { throw AimError.auth("尚未登录") }
        try await backend.revokeDevice(deviceID)
    }

    /// 下线除本机外的其它设备；返回被撤销的数量。
    func revokeOtherDevices() async throws -> Int {
        guard session != nil else { throw AimError.auth("尚未登录") }
        return try await backend.revokeOtherDevices()
    }

    func logoutAllDevices() async throws -> Int {
        guard session != nil else { throw AimError.auth("尚未登录") }
        return try await backend.logoutAllDevices()
    }

    func scanQrLogin(qrContent: String) async throws -> QrLoginTarget {
        guard session != nil else { throw AimError.auth("尚未登录") }
        let target = try await backend.scanQrLogin(ticket: qrContent)
        guard !target.qrLoginID.isEmpty else {
            throw AimError(kind: .sdk, message: "二维码无效或已过期")
        }
        return target
    }

    func confirmQrLogin(_ target: QrLoginTarget, approve: Bool) async throws -> String {
        guard session != nil else { throw AimError.auth("尚未登录") }
        return try await backend.confirmQrLogin(qrLoginID: target.qrLoginID, approve: approve)
    }

    // MARK: - 资料

    /// 以 AIM 为准刷新本地资料（昵称/头像/用户名以 SDK 返回为准）。空值不覆盖已有非空昵称头像。
    ///
    /// 用户名例外：服务端是唯一权威，未设置时必须同步成空串（否则清除用户名后界面还会残留旧值）。
    func refreshProfile() async {
        guard var current = session else { return }
        guard let users = try? await backend.usersInfo(ids: [current.userID]),
              let me = users.first else { return }
        let nickname = me.nickname.isEmpty ? current.nickname : me.nickname
        let faceURL = me.faceURL.isEmpty ? current.faceURL : me.faceURL
        let userName = me.userName
        guard nickname != current.nickname || faceURL != current.faceURL || userName != current.userName else { return }
        current.nickname = nickname
        current.faceURL = faceURL
        current.userName = userName
        session = current
        store.upsert(current, makeActive: false)
        savedAccounts = store.sessions()
    }

    // MARK: - 公开用户名（user_name）

    /// 读取自己的用户名并落到本地会话；空串表示未设置，不抛错。
    @discardableResult
    func refreshUserName() async -> String {
        guard session != nil else { return "" }
        guard let state = try? await backend.myUserName() else { return session?.userName ?? "" }
        updateSession { $0.userName = state.userName }
        return state.userName
    }

    /// 设置 / 修改 / 清除（传空串）用户名。唯一性与格式由服务端判定，失败时原用户名不变。
    @discardableResult
    func setUserName(_ userName: String) async throws -> String {
        guard session != nil else { throw AimError.auth("尚未登录") }
        let trimmed = userName.trimmingCharacters(in: .whitespacesAndNewlines)
        let state = try await backend.setUserName(trimmed)
        updateSession { $0.userName = state.userName }
        return state.userName
    }

    func checkUserName(_ userName: String) async throws -> SDKUserNameCheck {
        try await backend.checkUserName(userName)
    }

    /// 按用户名精确搜索（服务端不做模糊扫描），未命中返回 nil。
    func findUser(byUserName userName: String) async throws -> AimUser? {
        try await backend.searchUser(byUserName: userName)
    }

    func updateSession(_ mutate: (inout AccountSession) -> Void) {
        guard var current = session else { return }
        mutate(&current)
        session = current
        store.upsert(current, makeActive: false)
        savedAccounts = store.sessions()
    }

    /// 把账户中心（Logto）的资料写回 AIM——对齐 Android「从账户中心同步资料」。
    ///
    /// 账户中心是身份源：昵称与头像以它为准。这里只做「拉取 → 写入 AIM」，
    /// 不回写账户中心，避免两端互相覆盖。
    @discardableResult
    func syncProfileFromAccountCenter() async throws -> String {
        guard session != nil else { throw AimError.auth("尚未登录") }
        var cached = accountCenterProfile
        if cached == nil { cached = await logto.fetchProfile() }
        guard let profile = cached else { throw AimError.closed("账户中心暂时取不到资料，请稍后重试") }
        guard !(profile.nickname.isEmpty && profile.avatarURL.isEmpty) else {
            throw AimError.state("账户中心没有可同步的昵称或头像")
        }
        try await backend.updateSelfInfo(nickname: profile.nickname, faceURL: profile.avatarURL)
        accountCenterProfile = profile
        updateSession { s in
            if !profile.nickname.isEmpty { s.nickname = profile.nickname }
            if !profile.avatarURL.isEmpty { s.faceURL = profile.avatarURL }
        }
        return "已从账户中心同步资料"
    }

    static func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    static func expiry(of token: String, fallbackSeconds: Int64) -> Int64 {
        let fromToken = JWT.expiresAt(token)
        if fromToken > 0 { return fromToken }
        let seconds = fallbackSeconds > 0 ? fallbackSeconds : 3600
        return nowMs() + seconds * 1000
    }
}
