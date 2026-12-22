import Foundation

/// 二维码 / 邀请的唯一业务入口。
///
/// 所有邀请的创建、刷新、解析、接受、撤销都调用 AIM SDK Core（`im.*Invite` 系列），
/// 不在客户端复制邀请业务规则：有效期、次数、审核、撤销状态全部以服务端返回为准。
@MainActor
final class InviteService {
    private let backend: AIMBackend
    private let userID: String
    private let store: InviteStore

    init(backend: AIMBackend, userID: String, store: InviteStore = .shared) {
        self.backend = backend
        self.userID = userID
        self.store = store
    }

    // MARK: - 我的个人二维码

    func cachedFriendInvite() -> QrInvite? {
        guard !userID.isEmpty else { return nil }
        guard let cached = store.friendInvite(userID: userID), cached.isUsable() else { return nil }
        return cached
    }

    func createFriendInvite() async throws -> QrInvite {
        let invite = try QrInvite(create: try await backend.createFriendInvite())
        store.saveFriend(invite, userID: userID)
        return invite
    }

    /// 主动刷新：让旧二维码立即失效，并生成新的邀请。
    func refreshFriendInvite() async throws -> QrInvite {
        let invite = try QrInvite(create: try await backend.refreshFriendInvite())
        store.saveFriend(invite, userID: userID)
        return invite
    }

    // MARK: - 群二维码

    func cachedGroupInvite(_ groupID: String) -> QrInvite? {
        guard !userID.isEmpty else { return nil }
        guard let cached = store.groupInvite(userID: userID, groupID: groupID), cached.isUsable() else { return nil }
        return cached
    }

    /// 生成群二维码。
    ///
    /// `replaceExisting = true` 时先撤销该群所有有效邀请（服务端列表 + 本地缓存），
    /// 保证「重新生成」之后旧二维码立刻失效。
    func createGroupInvite(groupID: String,
                           config: GroupInviteConfig,
                           replaceExisting: Bool = true) async throws -> QrInvite {
        guard !groupID.isEmpty else { throw AimError(kind: .sdk, message: "群 ID 为空") }
        let cached = store.groupInvite(userID: userID, groupID: groupID)

        if replaceExisting {
            var ids: [Int64] = []
            if let list = try? await backend.inviteList(page: 1, pageSize: 100, inviteType: InviteKind.group, status: InviteState.active) {
                ids += list.list.filter { $0.inviteType == InviteKind.group && $0.targetID == groupID }.map(\.id)
            }
            if let cached, cached.inviteID > 0 { ids.append(cached.inviteID) }
            for id in Set(ids.filter { $0 > 0 }) {
                _ = try? await backend.revokeInvite(inviteID: id)
                if cached?.inviteID == id { store.clearGroup(userID: userID, groupID: groupID) }
            }
        }

        let created = try await backend.createGroupInvite(groupID: groupID,
                                                          expireSeconds: config.expiry.seconds,
                                                          usageLimit: config.usage.limit,
                                                          approvalRequired: config.approvalRequired)
        let invite = try QrInvite(create: created)
        store.saveGroup(invite, userID: userID, groupID: groupID)
        return invite
    }

    /// 拉取服务端最新状态与使用次数。返回 nil 表示邀请已撤销 / 过期 / 用完 / 不存在。
    func syncGroupInvite(groupID: String, current: QrInvite) async throws -> QrInvite? {
        let page = try await backend.inviteList(page: 1, pageSize: 100, inviteType: InviteKind.group, status: nil)
        guard let matched = page.list.first(where: { $0.id == current.inviteID }) else {
            store.clearGroup(userID: userID, groupID: groupID)
            return nil
        }
        var updated = current
        updated.inviteID = matched.id
        updated.inviteType = matched.inviteType
        updated.targetID = matched.targetID
        updated.expireAt = matched.expireAt
        updated.usageLimit = matched.usageLimit
        updated.usageCount = matched.usageCount
        updated.approvalRequired = matched.approvalRequired
        updated.status = matched.status
        updated.statusName = matched.statusName
        updated.createdAt = matched.createdAt
        updated.updatedAt = matched.updatedAt

        if updated.isUsable() {
            store.saveGroup(updated, userID: userID, groupID: groupID)
            return updated
        }
        store.clearGroup(userID: userID, groupID: groupID)
        return nil
    }

    func revokeGroupInvite(groupID: String, inviteID: Int64) async throws -> Bool {
        let revoked = try await backend.revokeInvite(inviteID: inviteID)
        if revoked { store.clearGroup(userID: userID, groupID: groupID) }
        return revoked
    }

    // MARK: - 扫码后

    func resolve(_ tokenOrURL: String) async throws -> ResolvedInvite {
        let target = InviteQrParser.token(in: tokenOrURL) ?? tokenOrURL
        return ResolvedInvite(sdk: try await backend.resolveInvite(target))
    }

    func acceptFriend(_ tokenOrURL: String, reqMsg: String = "") async throws -> SDKInviteAcceptFriend {
        let target = InviteQrParser.token(in: tokenOrURL) ?? tokenOrURL
        return try await backend.acceptFriendInvite(target, reqMsg: reqMsg)
    }

    func acceptGroup(_ tokenOrURL: String, reqMsg: String = "") async throws -> SDKInviteAcceptGroup {
        let target = InviteQrParser.token(in: tokenOrURL) ?? tokenOrURL
        return try await backend.acceptGroupInvite(target, reqMsg: reqMsg)
    }

    // MARK: - 关系判断

    func friendRelation(_ targetUserID: String) async -> InviteRelation {
        guard !targetUserID.isEmpty else { return .none }
        if !userID.isEmpty, targetUserID == userID { return .selfUser }
        do {
            let friends = try await backend.friends()
            if friends.contains(where: { $0.friendUserID == targetUserID }) { return .friend }
            let applications = try await backend.friendApplications()
            let pending = applications.contains { request in
                request.handleResult == 0 &&
                    ((request.fromUserID == userID && request.toUserID == targetUserID) ||
                     (request.fromUserID == targetUserID && request.toUserID == userID))
            }
            return pending ? .pending : .none
        } catch {
            return .none
        }
    }

    func groupRelation(_ groupID: String) async -> InviteRelation {
        guard !groupID.isEmpty else { return .none }
        do {
            let groups = try await backend.groups()
            return groups.contains(where: { $0.groupID == groupID }) ? .member : .none
        } catch {
            return .none
        }
    }

    // MARK: - 错误文案

    /// 把 SDK 业务码翻译成用户能看懂的话（与 Android `QRRepository.describeError` 一致）。
    static func describe(_ error: Error) -> String {
        let aim = error.asAimError
        let mapped: String?
        switch aim.code {
        case 1901: mapped = "邀请不存在或链接无效"
        case 1902: mapped = "邀请已过期，请联系对方重新生成"
        case 1903: mapped = "邀请已被撤销，请联系对方获取新的二维码"
        case 1904: mapped = "邀请使用次数已用完"
        case 1905: mapped = "仅群主或管理员可以生成群二维码"
        case 1906: mapped = "邀请对应的用户或群不存在"
        case 1907: mapped = "已有待处理的好友申请，请勿重复发送"
        case 1908: mapped = "你已经是该群成员"
        case 1909: mapped = "群成员已满，暂时无法加入"
        case 1910: mapped = "你已被禁止加入该群"
        case 1301: mapped = "不能添加自己为好友"
        case 1302: mapped = "对方拒绝接收你的好友申请"
        case 1304: mapped = "你们已经是好友"
        case 1101: mapped = "用户不存在"
        case 1201: mapped = "群聊不存在"
        case 1204: mapped = "群聊已解散"
        case 4001: mapped = "邀请链接格式无效"
        default: mapped = nil
        }
        if let mapped { return mapped }
        return aim.displayMessage
    }
}
