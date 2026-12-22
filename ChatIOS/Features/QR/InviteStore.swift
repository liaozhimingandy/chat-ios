import Foundation

/// 邀请凭证的本地缓存（按登录账号隔离）。
///
/// 只缓存「上次创建出来的 token」，避免每次打开“我的二维码”都重新生成一个邀请
/// （每次生成都会产生新的服务端记录）。缓存里的凭证是否还有效仍以 `isUsable` 判断，
/// 真正状态以 SDK 返回为准。
final class InviteStore {
    static let shared = InviteStore()

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private func friendKey(_ userID: String) -> String { "aim.invite.friend.\(userID)" }

    private func groupKey(_ userID: String, _ groupID: String) -> String { "aim.invite.group.\(userID).\(groupID)" }

    func friendInvite(userID: String) -> QrInvite? {
        decode(defaults.string(forKey: friendKey(userID)))
    }

    func saveFriend(_ invite: QrInvite, userID: String) {
        encode(invite).map { defaults.set($0, forKey: friendKey(userID)) }
    }

    func clearFriend(userID: String) {
        defaults.removeObject(forKey: friendKey(userID))
    }

    func groupInvite(userID: String, groupID: String) -> QrInvite? {
        decode(defaults.string(forKey: groupKey(userID, groupID)))
    }

    func saveGroup(_ invite: QrInvite, userID: String, groupID: String) {
        encode(invite).map { defaults.set($0, forKey: groupKey(userID, groupID)) }
    }

    func clearGroup(userID: String, groupID: String) {
        defaults.removeObject(forKey: groupKey(userID, groupID))
    }

    private func decode(_ raw: String?) -> QrInvite? {
        guard let raw, let data = raw.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(QrInvite.self, from: data)
    }

    private func encode(_ invite: QrInvite) -> String? {
        guard let data = try? JSONEncoder().encode(invite) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
