import Foundation

/// 邀请类型（与 AIM SDK Core 的 `qr.InviteType` 对齐）。
enum InviteKind {
    static let friend = 1
    static let group = 2
}

/// 邀请状态（与 AIM SDK Core 的 `qr.InviteStatus` 对齐）。
enum InviteState {
    static let active = 1
    static let revoked = 2
    static let expired = 3
    static let exhausted = 4
}

/// 客户端展示用的邀请凭证。
///
/// 所有字段都来自 AIM SDK Core 的邀请接口：客户端**不生成** token，**不判断**邀请是否有效，
/// 只把 SDK 返回的结果排版给用户看。缓存仅用于“再次打开我的二维码时不必重新请求”。
struct QrInvite: Codable, Equatable {
    var token: String
    var inviteURL: String
    var inviteID: Int64
    var inviteType: Int
    var targetID: String
    var expireAt: Int64
    var usageLimit: Int
    var usageCount: Int
    var approvalRequired: Bool
    var status: Int
    var statusName: String
    var createdAt: Int64
    var updatedAt: Int64
    var reused: Bool
    var revokedOld: Int

    init(token: String,
         inviteURL: String,
         inviteID: Int64 = 0,
         inviteType: Int = 0,
         targetID: String = "",
         expireAt: Int64 = 0,
         usageLimit: Int = 0,
         usageCount: Int = 0,
         approvalRequired: Bool = false,
         status: Int = InviteState.active,
         statusName: String = "",
         createdAt: Int64 = 0,
         updatedAt: Int64 = 0,
         reused: Bool = false,
         revokedOld: Int = 0) {
        self.token = token
        self.inviteURL = inviteURL
        self.inviteID = inviteID
        self.inviteType = inviteType
        self.targetID = targetID
        self.expireAt = expireAt
        self.usageLimit = usageLimit
        self.usageCount = usageCount
        self.approvalRequired = approvalRequired
        self.status = status
        self.statusName = statusName
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.reused = reused
        self.revokedOld = revokedOld
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        token = c.string("token")
        inviteURL = c.string("inviteURL", "inviteUrl", "uri")
        inviteID = c.int64("inviteID", "inviteId", "id")
        inviteType = c.int("inviteType", "invite_type")
        targetID = c.string("targetID", "targetId", "target_id")
        expireAt = c.int64("expireAt", "expire_at")
        usageLimit = c.int("usageLimit", "usage_limit")
        usageCount = c.int("usageCount", "usage_count")
        approvalRequired = c.bool("approvalRequired", "approval_required")
        status = c.int("status")
        statusName = c.string("statusName", "status_name")
        createdAt = c.int64("createdAt", "created_at")
        updatedAt = c.int64("updatedAt", "updated_at")
        reused = c.bool("reused")
        revokedOld = c.int("revokedOld", "revoked_old")
    }

    /// 由 SDK 的创建/刷新结果构造，并把 `uri` 归一化成官方短链。
    ///
    /// SDK 的 `uri` 可能带查询参数或就是裸 token：`inviteURL` 一律按
    /// `https://im.alsoapp.com/invite/<token>/` 生成，保证二维码扫出来永远是官方域名。
    init(create: SDKInviteCreate) throws {
        let resolvedToken = create.token.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokenFromURI = InviteQrParser.token(in: create.uri)
        let token = resolvedToken.isEmpty ? (tokenFromURI ?? "") : resolvedToken
        guard !token.isEmpty else {
            throw AimError(kind: .sdk, message: "服务端未返回有效的邀请凭证")
        }
        self.init(token: token, inviteURL: InviteQrParser.buildInviteURL(token))
        reused = create.reused
        revokedOld = create.revokedOld
        if let invite = create.invite {
            inviteID = invite.id
            inviteType = invite.inviteType
            targetID = invite.targetID
            expireAt = invite.expireAt
            usageLimit = invite.usageLimit
            usageCount = invite.usageCount
            approvalRequired = invite.approvalRequired
            status = invite.status
            statusName = invite.statusName
            createdAt = invite.createdAt
            updatedAt = invite.updatedAt
        }
    }

    func isUsable(now: Date = Date()) -> Bool {
        if status == InviteState.revoked || status == InviteState.expired || status == InviteState.exhausted { return false }
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        if expireAt > 0 && expireAt <= nowMs { return false }
        if usageLimit > 0 && usageCount >= usageLimit { return false }
        return !token.isEmpty
    }

    /// 有效期配置：优先用 `createdAt → expireAt` 的跨度，避免过了几小时后从「7 天」变成「6 天」。
    func expiryDurationLabel(now: Date = Date()) -> String {
        if expireAt <= 0 { return "永久有效" }
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        let span = (createdAt > 0 && expireAt > createdAt) ? (expireAt - createdAt) : (expireAt - nowMs)
        if span <= 0 { return "已过期" }
        let minutes = max(1, span / 60_000)
        if minutes >= 24 * 60 {
            let days = (minutes + 24 * 60 - 1) / (24 * 60)
            return days == 1 ? "1 天" : "\(days) 天"
        }
        if minutes >= 60 { return "\((minutes + 59) / 60) 小时" }
        return "\(minutes) 分钟"
    }

    func expireAtLabel() -> String {
        if expireAt <= 0 { return "永久有效" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(expireAt) / 1000))
    }

    func expiryStatusLabel(now: Date = Date()) -> String {
        if expireAt <= 0 { return "永久有效" }
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        return expireAt <= nowMs ? "已过期" : "有效期至 \(expireAtLabel())"
    }

    func usageLabel() -> String {
        if usageLimit <= 0 {
            return usageCount > 0 ? "不限次数（已使用 \(usageCount) 次）" : "不限次数"
        }
        return "已使用 \(usageCount) / \(usageLimit) 次"
    }

    func approvalLabel() -> String {
        approvalRequired ? "需要管理员审核" : "无需审核"
    }

    func statusLabel() -> String {
        switch status {
        case InviteState.active: return "有效"
        case InviteState.revoked: return "已撤销"
        case InviteState.expired: return "已过期"
        case InviteState.exhausted: return "已用完"
        default: return statusName.isEmpty ? "未知" : statusName
        }
    }
}

/// `im.resolveInvite` 里的用户公开资料。
struct InviteUserProfile: Equatable {
    let userID: String
    let nickname: String
    let faceURL: String

    var displayName: String { nickname.isEmpty ? userID : nickname }

    init(userID: String, nickname: String = "", faceURL: String = "") {
        self.userID = userID
        self.nickname = nickname
        self.faceURL = faceURL
    }

    init(sdk: SDKInviteUserProfile) {
        self.init(userID: sdk.userID, nickname: sdk.nickname, faceURL: sdk.faceURL)
    }
}

/// `im.resolveInvite` 里的群公开资料（不含成员列表）。
struct InviteGroupProfile: Equatable {
    let groupID: String
    let groupName: String
    let faceURL: String
    let notification: String
    let introduction: String
    let ownerUserID: String
    let memberCount: Int
    let status: Int
    let needVerification: Int

    var displayName: String {
        let trimmed = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "群聊" : trimmed
    }

    init(sdk: SDKInviteGroupProfile) {
        groupID = sdk.groupID
        groupName = sdk.groupName
        faceURL = sdk.faceURL
        notification = sdk.notification
        introduction = sdk.introduction
        ownerUserID = sdk.ownerUserID
        memberCount = sdk.memberCount
        status = sdk.status
        needVerification = sdk.needVerification
    }
}

/// 解析邀请后的结果：只用于展示 + 决定「加好友 / 入群」按钮的形态。
struct ResolvedInvite: Equatable {
    let inviteType: Int
    let inviteTypeName: String
    let inviteStatus: Int
    let targetID: String
    let user: InviteUserProfile?
    let group: InviteGroupProfile?
    let approvalRequired: Bool
    let expireAt: Int64
    let usageLimit: Int
    let remainingUses: Int

    var isFriendInvite: Bool { inviteType == InviteKind.friend }
    var isGroupInvite: Bool { inviteType == InviteKind.group }

    init(sdk: SDKResolvedInvite) {
        inviteType = sdk.inviteType
        inviteTypeName = sdk.inviteTypeName
        inviteStatus = sdk.inviteStatus
        targetID = sdk.targetID
        user = sdk.user.map(InviteUserProfile.init(sdk:))
        group = sdk.group.map(InviteGroupProfile.init(sdk:))
        approvalRequired = sdk.approvalRequired
        expireAt = sdk.expireAt
        usageLimit = sdk.usageLimit
        remainingUses = sdk.remainingUses
    }

    func isUsable(now: Date = Date()) -> Bool {
        if inviteStatus != InviteState.active { return false }
        let nowMs = Int64(now.timeIntervalSince1970 * 1000)
        if expireAt > 0 && expireAt <= nowMs { return false }
        if usageLimit > 0 && remainingUses <= 0 { return false }
        return true
    }
}

/// 邀请目标与当前用户的关系，用来把「加好友」按钮变成「已是好友」。
enum InviteRelation {
    case none
    case selfUser
    case friend
    case pending
    case member
}

/// 群邀请的有效期选项。
enum InviteExpiryOption: String, CaseIterable, Identifiable {
    case permanent
    case oneDay
    case sevenDays
    case thirtyDays

    var id: String { rawValue }

    var label: String {
        switch self {
        case .permanent: return "永久有效"
        case .oneDay: return "1 天"
        case .sevenDays: return "7 天"
        case .thirtyDays: return "30 天"
        }
    }

    var seconds: Int64 {
        switch self {
        case .permanent: return 0
        case .oneDay: return 24 * 60 * 60
        case .sevenDays: return 7 * 24 * 60 * 60
        case .thirtyDays: return 30 * 24 * 60 * 60
        }
    }
}

/// 群邀请的可用次数选项。
enum InviteUsageOption: String, CaseIterable, Identifiable {
    case unlimited
    case ten
    case fifty
    case hundred
    case fiveHundred

    var id: String { rawValue }

    var label: String {
        switch self {
        case .unlimited: return "不限次数"
        case .ten: return "10 次"
        case .fifty: return "50 次"
        case .hundred: return "100 次"
        case .fiveHundred: return "500 次"
        }
    }

    var limit: Int {
        switch self {
        case .unlimited: return 0
        case .ten: return 10
        case .fifty: return 50
        case .hundred: return 100
        case .fiveHundred: return 500
        }
    }
}

/// 生成群二维码前的配置。
struct GroupInviteConfig: Equatable {
    var expiry: InviteExpiryOption = .sevenDays
    var usage: InviteUsageOption = .hundred
    var approvalRequired: Bool = false

    /// 与产品约定一致的第一版默认值：7 天、100 次、无需审核。
    static let standard = GroupInviteConfig()

    var summary: String {
        "\(expiry.label) · \(usage.label) · \(approvalRequired ? "需审核" : "无需审核")"
    }
}
