import Foundation

/// 本机已保存的登录会话。
///
/// `localAccountID` 是**稳定**的本地账号 UUID：首次登录该 userID 时生成一次并持久化，
/// 后续登录、Token 刷新、重装前恢复都复用同一个值。它用于隔离本地数据上下文，
/// 不允许每次登录随机生成（否则本地缓存会分裂，历史消息会“消失”）。
struct AccountSession: Codable, Equatable, Identifiable, Sendable {
    var userID: String
    var localAccountID: String
    var token: String
    var refreshToken: String = ""
    var deviceID: String = ""
    var nickname: String = ""
    var faceURL: String = ""
    /// 公开用户名（可空）：与 nickname 分开存储，空串代表未设置。
    var userName: String = ""
    var expiresAtMs: Int64 = 0
    var lastLoginAtMs: Int64 = 0
    /// 是否为账户中心（Logto）登录：只有这类会话能同步账户中心资料。
    var fromAccountCenter: Bool = false

    var id: String { userID }

    var isExpired: Bool {
        guard expiresAtMs > 0 else { return false }
        return expiresAtMs <= Int64(Date().timeIntervalSince1970 * 1000)
    }

    var isExpiringSoon: Bool {
        guard expiresAtMs > 0 else { return false }
        return expiresAtMs <= Int64(Date().timeIntervalSince1970 * 1000) + 60_000
    }
}

/// 会话仓库：多账号列表 + 默认账号，落盘在 Keychain。
final class SessionStore: @unchecked Sendable {
    private let lock = NSLock()
    private let account = Keychain.Item.sessionVault

    private struct Payload: Codable {
        var sessions: [AccountSession] = []
        var lastHomeUserID: String = ""
    }

    private func load() -> Payload {
        guard let data = Keychain.get(account: account),
              let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            return Payload()
        }
        return payload
    }

    private func save(_ payload: Payload) {
        guard let data = try? JSONEncoder().encode(payload) else { return }
        Keychain.set(data, account: account)
    }

    func sessions() -> [AccountSession] {
        lock.lock(); defer { lock.unlock() }
        return load().sessions
    }

    func session(userID: String) -> AccountSession? {
        sessions().first { $0.userID == userID }
    }

    func lastHomeUserID() -> String {
        lock.lock(); defer { lock.unlock() }
        return load().lastHomeUserID
    }

    func setLastHomeUser(_ userID: String) {
        guard !userID.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        var payload = load()
        payload.lastHomeUserID = userID
        save(payload)
    }

    /// 默认账号：最后在主页运行的账号；没有则取最近登录的账号。
    func defaultSession() -> AccountSession? {
        lock.lock(); defer { lock.unlock() }
        let payload = load()
        if let s = payload.sessions.first(where: { $0.userID == payload.lastHomeUserID }) { return s }
        return payload.sessions.max { $0.lastLoginAtMs < $1.lastLoginAtMs }
    }

    func upsert(_ session: AccountSession, makeActive: Bool) {
        lock.lock(); defer { lock.unlock() }
        var payload = load()
        var incoming = session
        if let idx = payload.sessions.firstIndex(where: { $0.userID == session.userID }) {
            // 保留已有的稳定本地账号 UUID，不允许被覆盖成新值。
            incoming.localAccountID = payload.sessions[idx].localAccountID.isEmpty
                ? Self.newLocalAccountID()
                : payload.sessions[idx].localAccountID
            payload.sessions[idx] = incoming
        } else {
            if incoming.localAccountID.isEmpty { incoming.localAccountID = Self.newLocalAccountID() }
            payload.sessions.append(incoming)
        }
        if makeActive { payload.lastHomeUserID = session.userID }
        save(payload)
    }

    func updateTokens(userID: String, token: String, refreshToken: String, expiresAtMs: Int64) {
        lock.lock(); defer { lock.unlock() }
        var payload = load()
        guard let idx = payload.sessions.firstIndex(where: { $0.userID == userID }) else { return }
        payload.sessions[idx].token = token
        if !refreshToken.isEmpty { payload.sessions[idx].refreshToken = refreshToken }
        payload.sessions[idx].expiresAtMs = expiresAtMs
        save(payload)
    }

    func remove(userID: String) {
        lock.lock(); defer { lock.unlock() }
        var payload = load()
        payload.sessions.removeAll { $0.userID == userID }
        if payload.lastHomeUserID == userID { payload.lastHomeUserID = payload.sessions.last?.userID ?? "" }
        save(payload)
    }

    func clearAll() {
        lock.lock(); defer { lock.unlock() }
        save(Payload())
    }

    static func newLocalAccountID() -> String {
        UUID().uuidString.lowercased()
    }
}
