import Foundation

// MARK: - 内容类型（与 AIM Server / Android 完全一致）

enum ContentTypes {
    static let text = 101
    static let picture = 102
    static let voice = 103
    static let video = 104
    static let file = 105
    static let atText = 106
    static let merger = 107
    static let card = 108
    static let location = 109
    static let custom = 110
    static let revoke = 111
    static let typing = 113
    static let quote = 114
    static let advancedText = 117
    static let markdown = 118
    static let voiceCall = 123
    static let videoCall = 124
    static let revokeNotification = 2101
    static let deleteNotification = 2102
}

// MARK: - 群聊 @ 提及（与 SDK Core / Server 协议字段一致）

enum MentionTypes {
    static let user = "user"
    static let all = "all"
    static let allName = "所有人"
    static let allTag = "AtAllTag"
    static let maxCount = 10
    static let schemaVersion = 1
}

/// 结构化 mention：start/length 为 UTF-16 code unit 偏移。
struct MentionElem: Codable, Equatable, Sendable {
    var type: String
    var userID: String
    var displayName: String
    var start: Int
    var length: Int
    var order: Int

    var isAll: Bool { type == MentionTypes.all }
    var end: Int { start + length }
    var label: String { isAll ? "@\(MentionTypes.allName)" : "@\(displayName)" }

    init(type: String, userID: String, displayName: String, start: Int, length: Int, order: Int) {
        self.type = type
        self.userID = userID
        self.displayName = displayName
        self.start = start
        self.length = length
        self.order = order
    }

    init?(json: [String: Any], fallbackOrder: Int) {
        let type = (json["type"] as? String) ?? MentionTypes.user
        let userID = (json["userID"] as? String) ?? ""
        let displayName = (json["displayName"] as? String) ?? ""
        let start = (json["start"] as? Int) ?? Int((json["start"] as? NSNumber)?.intValue ?? 0)
        let length = (json["length"] as? Int) ?? Int((json["length"] as? NSNumber)?.intValue ?? 0)
        if type == MentionTypes.all {
            self.init(type: type, userID: MentionTypes.allTag, displayName: MentionTypes.allName,
                      start: start, length: length, order: (json["order"] as? Int) ?? fallbackOrder)
        } else {
            guard !displayName.isEmpty, start >= 0, length > 0 else { return nil }
            self.init(type: type, userID: userID, displayName: displayName,
                      start: start, length: length, order: (json["order"] as? Int) ?? fallbackOrder)
        }
    }
}

/// 发送状态。只表达客户端真实掌握的三态，不伪造“已送达/已读”。
enum MessageStatus {
    static let sending = 1
    static let sent = 2
    static let failed = 3
}

struct ChatMessage: Identifiable, Equatable, Sendable {
    var clientMsgID: String
    var serverMsgID: String = ""
    var sendID: String = ""
    var recvID: String = ""
    var groupID: String = ""
    var sessionType: Int = 1
    var contentType: Int = ContentTypes.text
    var content: String = ""
    /// 毫秒时间戳
    var sendTime: Int64 = 0
    var status: Int = MessageStatus.sent
    var senderNickname: String = ""
    var senderFaceURL: String = ""
    var seq: Int64 = 0

    var id: String { clientMsgID.isEmpty ? "srv-\(serverMsgID)" : clientMsgID }

    var isGroup: Bool { sessionType == 3 || !groupID.isEmpty }

    var isRevoked: Bool {
        contentType == ContentTypes.revokeNotification || contentType == ContentTypes.revoke
    }

    var isNotice: Bool { MessageContent.notices[contentType] != nil }

    func isMine(_ myUserID: String) -> Bool { !myUserID.isEmpty && sendID == myUserID }

    var body: MessageBody { MessageContent.decode(self) }

    var preview: String { body.shortText }
}

// MARK: - 会话

struct ConversationItem: Identifiable, Equatable, Sendable {
    var conversationID: String
    var isGroup: Bool
    var peerID: String = ""
    var title: String
    var faceURL: String = ""
    var unreadCount: Int = 0
    var isPinned: Bool = false
    var isMuted: Bool = false
    var draft: String = ""
    var preview: String = ""
    var previewTime: Int64 = 0
    var failed: Bool = false
    var dissolved: Bool = false
    var manualUnread: Bool = false
    var isSystem: Bool = false
    var groupAtType: Int = 0

    var id: String { conversationID }

    var hasBadge: Bool { unreadCount > 0 || manualUnread }

    /// 1/3 表示有人 @ 我，2 表示 @ 所有人，其余不展示提醒标签。
    var mentionLabel: String {
        switch groupAtType {
        case 1, 3: return "[有人@我]"
        case 2: return "[@所有人]"
        default: return ""
        }
    }

    var hasMentionReminder: Bool { groupAtType == 1 || groupAtType == 2 || groupAtType == 3 }
}

// MARK: - 联系人 / 群组

struct Friend: Identifiable, Equatable, Sendable {
    var friendUserID: String
    var nickname: String = ""
    var faceURL: String = ""
    var remark: String = ""
    var isPinned: Bool = false
    var ex: String = ""
    var createTime: Int64 = 0

    var id: String { friendUserID }
    var displayName: String { remark.isEmpty ? (nickname.isEmpty ? friendUserID : nickname) : remark }

    var tags: [String] {
        guard let data = ex.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let arr = obj["tags"] as? [String] else { return [] }
        return arr.filter { !$0.isEmpty }
    }
}

struct FriendRequest: Identifiable, Equatable, Sendable {
    var fromUserID: String
    var toUserID: String = ""
    var nickname: String = ""
    var faceURL: String = ""
    var reqMsg: String = ""
    var handleResult: Int = 0
    var createTime: Int64 = 0

    var id: String { fromUserID }
    var isPending: Bool { handleResult == 0 }
}

struct GroupInfo: Identifiable, Equatable, Sendable {
    var groupID: String
    var groupName: String = ""
    var faceURL: String = ""
    var ownerUserID: String = ""
    var memberCount: Int = 0
    var introduction: String = ""
    var notification: String = ""
    var createTime: Int64 = 0
    var groupType: Int = 0
    var status: Int = 0

    var id: String { groupID }
    var displayName: String { groupName.trimmingCharacters(in: .whitespaces).isEmpty ? "群聊" : groupName }
}

struct GroupMember: Identifiable, Equatable, Sendable {
    var groupID: String
    var userID: String
    var nickname: String = ""
    var faceURL: String = ""
    var roleLevel: Int = 20
    var joinTime: Int64 = 0
    var muteEndTime: Int64 = 0

    var id: String { userID }
    var displayName: String { nickname.isEmpty ? userID : nickname }
    var isOwner: Bool { roleLevel == 100 }
    var isAdmin: Bool { roleLevel == 60 }
    var isMuted: Bool { muteEndTime > Int64(Date().timeIntervalSince1970 * 1000) }
    var roleLabel: String { isOwner ? "群主" : (isAdmin ? "管理员" : "成员") }
}

// MARK: - 账号 / 设备 / 凭证

struct AimUser: Equatable, Sendable {
    var userID: String
    var nickname: String = ""
    var faceURL: String = ""
    var createTime: Int64 = 0
    /// 用户自定义公开用户名（可空）。与 nickname 完全分开：nickname 可重复，userName 全局唯一。
    /// 未设置时为空串，属于正常状态，界面不应把它退化成 userID 或 nickname。
    var userName: String = ""

    var displayName: String { nickname.isEmpty ? userID : nickname }
    /// 名片/列表里展示的身份标签：有用户名用 `@name`，没有则回退用户 ID（用户 ID 才是稳定标识）。
    var identityLabel: String { userName.isEmpty ? userID : "@\(userName)" }
}

struct AimTokens: Equatable, Sendable {
    var userID: String
    var deviceID: String
    var accessToken: String
    var refreshToken: String
    var expiresIn: Int64 = 0
    var refreshExpiresIn: Int64 = 0
}

struct AimDevice: Identifiable, Equatable, Sendable {
    var deviceID: String
    var deviceType: String = ""
    var deviceName: String = ""
    var platform: String = ""
    var lastActiveAt: String = ""
    var status: String = ""
    var isCurrent: Bool = false
    var lastLoginAt: String = ""
    var firstLoginAt: String = ""
    var osVersion: String = ""
    var appVersion: String = ""

    var id: String { deviceID }

    var typeLabel: String {
        switch deviceType {
        case "android": return "Android"
        case "ios": return "iOS"
        case "web": return "网页"
        case "desktop": return "桌面端"
        default: return deviceType.isEmpty ? "未知设备" : deviceType
        }
    }
}

/// 设备登录事件（SDK `auth.deviceEvents`）：用于两端会话状态对不齐时的补偿查询。
struct AimDeviceEvent: Identifiable, Equatable, Sendable {
    var eventID: String
    var action: String
    var deviceID: String
    var deviceType: String = ""
    var deviceName: String = ""
    var platform: String = ""
    var timestamp: Int64 = 0

    var id: String { eventID }
}

/// 多端同步设置文档（SDK `auth.getSettings` / `auth.saveSettings`）。
///
/// `values` 是服务端原样回传的 JSON 对象，元素类型未知（`Any`），严格意义上不可 Sendable；
/// 这里按「解码后只读」的约定显式声明 `@unchecked Sendable`，否则在 Sendable 协议里无法返回。
struct AimUserSettingsDoc: Equatable, @unchecked Sendable {
    var version: Int = 0
    var updatedAt: Int64 = 0
    var values: [String: Any] = [:]

    static func == (lhs: AimUserSettingsDoc, rhs: AimUserSettingsDoc) -> Bool {
        lhs.version == rhs.version && lhs.updatedAt == rhs.updatedAt
    }
}

struct QrLoginTarget: Equatable, Sendable {
    var qrLoginID: String = ""
    var status: String = ""
    var deviceType: String = ""
    var deviceName: String = ""
    var platform: String = ""
    var osVersion: String = ""
    var appVersion: String = ""
    var requestedAt: String = ""
    var expiresIn: Int64 = 0
}

struct UploadedMedia: Equatable, Sendable {
    var url: String
    var name: String
    var size: Int64
    var mime: String
}

struct CallHistoryEntry: Identifiable, Equatable, Sendable, Codable {
    var callID: String
    var peerID: String = ""
    var peerName: String = ""
    var groupID: String = ""
    var groupName: String = ""
    var video: Bool = false
    var outgoing: Bool = true
    var groupCall: Bool = false
    var status: String = "ended"
    var startedAt: Int64 = 0
    var endedAt: Int64 = 0
    var durationSeconds: Int64 = 0
    var endReason: String = ""

    var id: String { callID }
}
