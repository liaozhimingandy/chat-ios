import Foundation

// MARK: - SDK 原始 DTO（宽松解码）

/// 任意键，用于兼容服务端/旧 SDK 的 `conversationID` / `conversationId` / `conversation_id` 差异。
struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int?

    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { self.stringValue = "\(intValue)"; self.intValue = intValue }
    init(_ string: String) { self.stringValue = string }
}

extension KeyedDecodingContainer where Key == AnyKey {
    func first<T: Decodable>(_ type: T.Type, _ keys: [String]) -> T? {
        for key in keys {
            if let value = try? decodeIfPresent(type, forKey: AnyKey(key)) {
                return value
            }
        }
        return nil
    }

    func string(_ keys: String...) -> String {
        first(String.self, keys) ?? ""
    }

    func int(_ keys: String...) -> Int {
        if let v = first(Int.self, keys) { return v }
        if let s = first(String.self, keys), let v = Int(s) { return v }
        return 0
    }

    func int64(_ keys: String...) -> Int64 {
        if let v = first(Int64.self, keys) { return v }
        if let i = first(Int.self, keys) { return Int64(i) }
        if let s = first(String.self, keys), let v = Int64(s) { return v }
        return 0
    }

    func bool(_ keys: String...) -> Bool {
        if let v = first(Bool.self, keys) { return v }
        if let i = first(Int.self, keys) { return i != 0 }
        return false
    }
}

/// 会话（SDK 原始结构，字段按需取值）。
struct SDKConversation: Decodable, Sendable {
    let conversationID: String
    let conversationType: Int
    let showName: String
    let faceURL: String
    let unreadCount: Int
    let latestMsg: String
    let latestMsgSendTime: Int64
    let isPinned: Bool
    let recvMsgOpt: Int
    let draftText: String
    let groupID: String
    let userID: String
    let groupType: Int
    let memberCount: Int
    let isSystem: Bool
    let groupAtType: Int

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        conversationID = c.string("conversationID", "conversationId", "conversation_id")
        conversationType = c.int("conversationType", "conversation_type")
        showName = c.string("showName", "show_name")
        faceURL = c.string("faceURL", "faceUrl", "face_url")
        unreadCount = c.int("unreadCount", "unread_count")
        latestMsg = c.string("latestMsg", "latest_msg", "latestMsgContent")
        latestMsgSendTime = c.int64("latestMsgSendTime", "latest_msg_send_time", "latestMsgTime")
        isPinned = c.bool("isPinned", "is_pinned", "pinned")
        recvMsgOpt = c.int("recvMsgOpt", "recv_msg_opt")
        draftText = c.string("draftText", "draft_text", "draft")
        groupID = c.string("groupID", "groupId", "group_id")
        userID = c.string("userID", "userId", "user_id")
        groupType = c.int("groupType", "group_type")
        memberCount = c.int("memberCount", "member_count")
        isSystem = c.bool("isSystem", "is_system")
        groupAtType = c.int("groupAtType", "group_at_type")
    }
}

struct SDKMessagePage: Decodable, Sendable {
    let messageList: [SDKMessage]
    let isEnd: Bool
    let nextCursor: String

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        messageList = c.first([SDKMessage].self, ["messageList", "messages", "list"]) ?? []
        isEnd = c.bool("isEnd", "is_end")
        nextCursor = c.string("nextCursor", "next_cursor", "startClientMsgID")
    }
}

/// SDK 原始消息结构。整体保留成字典，交给 `ChatMessage(json:)` 做字段兜底。
struct SDKMessage: Decodable, Sendable {
    let json: [String: Any]

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let dict = try container.decode([String: JSONValue].self)
        json = dict.compactMapValues { $0.rawValue }
    }

    var chatMessage: ChatMessage? { ChatMessage(json: json) }
}

/// 把任意 JSON 转成 Foundation 可用的值。
struct JSONValue: Decodable {
    let rawValue: Any?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            rawValue = nil
        } else if let v = try? container.decode(Bool.self) {
            rawValue = v
        } else if let v = try? container.decode(Int64.self) {
            rawValue = v
        } else if let v = try? container.decode(Double.self) {
            rawValue = v
        } else if let v = try? container.decode(String.self) {
            rawValue = v
        } else if let v = try? container.decode([String: JSONValue].self) {
            rawValue = v.mapValues { $0.rawValue }
        } else if let v = try? container.decode([JSONValue].self) {
            rawValue = v.map { $0.rawValue }
        } else {
            rawValue = nil
        }
    }
}

/// 单聊快照。
struct CallSnapshot: Decodable, Sendable, Equatable {
    let callID: String
    let roomName: String
    let callType: Int
    let callerID: String
    let calleeID: String
    let state: Int
    let stateName: String
    let terminal: Bool
    let endReason: String
    let createTime: Int64
    let answeredTime: Int64
    let endTime: Int64
    let participants: [ParticipantSnapshot]

    var isVideo: Bool { callType == 2 }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        callID = c.string("callID", "callId")
        roomName = c.string("roomName", "room_name")
        callType = c.int("callType", "call_type")
        callerID = c.string("callerID", "callerId", "caller_id")
        calleeID = c.string("calleeID", "calleeId", "callee_id")
        state = c.int("state")
        stateName = c.string("stateName", "state_name")
        terminal = c.bool("terminal")
        endReason = c.string("endReason", "end_reason")
        createTime = c.int64("createTime", "create_time")
        answeredTime = c.int64("answeredTime", "answered_time")
        endTime = c.int64("endTime", "end_time")
        participants = c.first([ParticipantSnapshot].self, ["participants"]) ?? []
    }

    /// 通话计时基准：必须用真正接通的时间，没有则返回 0（不伪造计时）。
    var connectedAtMs: Int64 { answeredTime > 0 ? answeredTime : 0 }
}

struct ParticipantSnapshot: Decodable, Sendable, Equatable {
    let userID: String
    let identity: String
    let deviceID: String

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        userID = c.string("userID", "userId", "user_id")
        identity = c.string("identity")
        deviceID = c.string("deviceID", "deviceId", "device_id")
    }
}

/// 群通话快照。
struct GroupCallSnapshot: Decodable, Sendable, Equatable {
    let callID: String
    let groupID: String
    let roomName: String
    let callType: Int
    let initiatorID: String
    let businessState: Int
    let businessStateName: String
    let maxParticipants: Int
    let occupiedParticipants: Int
    let startedAt: Int64
    let selfState: Int
    let selfStateName: String
    let mediaState: String
    let localAudioEnabled: Bool
    let localVideoEnabled: Bool
    let participants: [GroupCallParticipant]

    var isVideo: Bool { callType == 2 }
    var isEnded: Bool { businessStateName.lowercased().contains("end") }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        callID = c.string("callID", "callId")
        groupID = c.string("groupID", "groupId", "group_id")
        roomName = c.string("roomName", "room_name")
        callType = c.int("callType", "call_type")
        initiatorID = c.string("initiatorID", "initiatorId", "initiator_id")
        businessState = c.int("businessState", "business_state")
        businessStateName = c.string("businessStateName", "business_state_name")
        maxParticipants = c.int("maxParticipants", "max_participants")
        occupiedParticipants = c.int("occupiedParticipants", "occupied_participants")
        startedAt = c.int64("startedAt", "started_at", "startedTime", "started_time")
        selfState = c.int("selfState", "self_state")
        selfStateName = c.string("selfStateName", "self_state_name")
        mediaState = c.string("mediaState", "media_state")
        localAudioEnabled = c.bool("localAudioEnabled", "local_audio_enabled")
        localVideoEnabled = c.bool("localVideoEnabled", "local_video_enabled")
        participants = c.first([GroupCallParticipant].self, ["participants"]) ?? []
    }
}

struct GroupCallParticipant: Decodable, Sendable, Equatable {
    let userID: String
    let deviceID: String
    let identity: String
    let state: Int
    let stateName: String
    let isLocal: Bool

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        userID = c.string("userID", "userId", "user_id")
        deviceID = c.string("deviceID", "deviceId", "device_id")
        identity = c.string("identity")
        state = c.int("state")
        stateName = c.string("stateName", "state_name")
        isLocal = c.bool("isLocal", "is_local")
    }
}

struct SDKStatus: Decodable, Sendable {
    let protocolVersion: String
    let handle: String
    let initialized: Bool
    let state: String
    let login: Int
    let userID: String
    let deviceID: String

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        protocolVersion = c.string("protocol", "protocolVersion")
        handle = c.string("handle")
        initialized = c.bool("initialized")
        state = c.string("state")
        login = c.int("login")
        userID = c.string("userID", "userId")
        deviceID = c.string("deviceID", "deviceId")
    }
}

struct SDKIdentity: Decodable, Sendable {
    let userID: String
    let deviceID: String
    let login: Int
    let state: String

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        userID = c.string("userID", "userId", "user_id")
        deviceID = c.string("deviceID", "deviceId", "device_id")
        login = c.int("login")
        state = c.string("state")
    }
}

struct SDKUserInfo: Decodable, Sendable {
    let userID: String
    let nickname: String
    let faceURL: String
    let createTime: Int64
    /// 公开用户名（可空）：空串表示未设置，不是错误。
    let userName: String

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        userID = c.string("userID", "userId", "user_id")
        nickname = c.string("nickname", "nickName")
        faceURL = c.string("faceURL", "faceUrl", "face_url")
        createTime = c.int64("createTime", "create_time")
        userName = c.string("userName", "user_name")
    }
}

/// 自己的公开用户名状态：`set == false` 表示未设置（空状态，不是错误）。
struct SDKUserNameState: Decodable, Sendable {
    let userName: String
    let set: Bool
    let normalized: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        let name = c.string("userName", "user_name")
        userName = name
        set = c.first(Bool.self, ["set"]) ?? !name.isEmpty
        normalized = c.first(String.self, ["normalized"])
    }
}

/// 用户名可用性检查（仅交互辅助，最终以设置接口的数据库唯一约束为准）。
struct SDKUserNameCheck: Decodable, Sendable {
    let available: Bool
    /// invalidFormat / taken / reserved / empty
    let reason: String
    let normalized: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        available = c.bool("available")
        reason = c.string("reason")
        normalized = c.first(String.self, ["normalized"])
    }
}

/// `user.getUsersInfo` 的返回是一个带 `usersInfo` 的对象。
struct SDKUsersInfoResult: Decodable, Sendable {
    let usersInfo: [SDKUserInfo]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        usersInfo = c.first([SDKUserInfo].self, ["usersInfo", "users"]) ?? []
    }
}

struct SDKFriend: Decodable, Sendable {
    let userID: String
    let nickname: String
    let faceURL: String
    let remark: String
    let isPinned: Bool
    let ex: String
    let createTime: Int64

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        userID = c.string("friendUserID", "userID", "userId")
        nickname = c.string("nickname", "nickName")
        faceURL = c.string("faceURL", "faceUrl")
        remark = c.string("remark", "remarkName")
        isPinned = c.bool("isPinned", "is_pinned")
        ex = c.string("ex")
        createTime = c.int64("createTime", "create_time")
    }
}

struct SDKFriendApplication: Decodable, Sendable {
    let fromUserID: String
    let toUserID: String
    let nickname: String
    let faceURL: String
    let reqMsg: String
    let handleResult: Int
    let createTime: Int64

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        fromUserID = c.string("fromUserID", "fromUserId", "from_user_id")
        toUserID = c.string("toUserID", "toUserId", "to_user_id")
        nickname = c.string("fromNickname", "nickname", "fromNickName")
        faceURL = c.string("fromFaceURL", "faceURL", "fromFaceUrl")
        reqMsg = c.string("reqMsg", "reqMessage", "req_msg")
        handleResult = c.int("handleResult", "handle_result")
        createTime = c.int64("createTime", "create_time")
    }
}

struct SDKGroupInfo: Decodable, Sendable {
    let groupID: String
    let groupName: String
    let faceURL: String
    let ownerUserID: String
    let memberCount: Int
    let introduction: String
    let notification: String
    let createTime: Int64
    let groupType: Int
    let status: Int

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        groupID = c.string("groupID", "groupId", "group_id")
        groupName = c.string("groupName", "group_name")
        faceURL = c.string("faceURL", "faceUrl")
        ownerUserID = c.string("ownerUserID", "ownerUserId", "owner_user_id")
        memberCount = c.int("memberCount", "member_count")
        introduction = c.string("introduction")
        notification = c.string("notification")
        createTime = c.int64("createTime", "create_time")
        groupType = c.int("groupType", "group_type")
        status = c.int("status")
    }
}

struct SDKGroupMember: Decodable, Sendable {
    let groupID: String
    let userID: String
    let nickname: String
    let faceURL: String
    let roleLevel: Int
    let joinTime: Int64
    let muteEndTime: Int64

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        groupID = c.string("groupID", "groupId")
        userID = c.string("userID", "userId", "user_id")
        nickname = c.string("nickname", "nickName")
        faceURL = c.string("faceURL", "faceUrl")
        roleLevel = c.int("roleLevel", "role_level")
        joinTime = c.int64("joinTime", "join_time")
        muteEndTime = c.int64("muteEndTime", "mute_end_time")
    }
}

/// 发送草稿：与 Go `client.OutgoingMessageDraft` 字段一一对应。
struct OutgoingDraft: Encodable, Sendable {
    enum Kind: String, Codable, Sendable {
        case text, atText, image, video, sound, file, location, quote, sticker, custom
    }

    var type: Kind
    var text: String? = nil
    var mentions: [MentionElem]? = nil
    var path: String? = nil
    var fileName: String? = nil
    var duration: Int64? = nil
    var videoType: String? = nil
    var snapshotPath: String? = nil
    var description: String? = nil
    var longitude: Double? = nil
    var latitude: Double? = nil
    var quoteMessage: [String: JSONValueBox]? = nil
    var customData: String? = nil
    var customExtension: String? = nil
    var customDescription: String? = nil
    var sticker: StickerPayload? = nil
    // 位置元数据（type == .location 时使用）。坐标始终是 WGS84 原始值，
    // coordinateSystem 只做标注；horizontalAccuracy <= 0 表示未知，不写进报文。
    var locationName: String? = nil
    var locationAddress: String? = nil
    var coordinateSystem: String? = nil
    var horizontalAccuracy: Double? = nil
    var locationType: String? = nil

    static func text(_ text: String) -> OutgoingDraft {
        OutgoingDraft(type: .text, text: text)
    }

    static func atText(text: String, mentions: [MentionElem], quotedMessage: [String: Any]? = nil) -> OutgoingDraft {
        OutgoingDraft(type: .atText, text: text, mentions: mentions,
                      quoteMessage: quotedMessage?.mapValues { JSONValueBox(value: $0) })
    }

    static func image(path: String) -> OutgoingDraft {
        OutgoingDraft(type: .image, path: path)
    }

    static func video(path: String, duration: Int64, snapshotPath: String? = nil, fileName: String? = nil) -> OutgoingDraft {
        OutgoingDraft(type: .video, path: path, fileName: fileName, duration: duration,
                      videoType: "mp4", snapshotPath: snapshotPath)
    }

    static func sound(path: String, duration: Int64) -> OutgoingDraft {
        OutgoingDraft(type: .sound, path: path, duration: duration)
    }

    static func file(path: String, name: String) -> OutgoingDraft {
        OutgoingDraft(type: .file, path: path, fileName: name)
    }

    static func quote(text: String, quotedMessage: [String: Any]) -> OutgoingDraft {
        OutgoingDraft(type: .quote, text: text,
                      quoteMessage: quotedMessage.mapValues { JSONValueBox(value: $0) })
    }

    /// Structured sticker draft. SDK Core wraps it into ContentType=110 CustomElem
/// with Extension="sticker" and description "[表情]"; no expiring URL is carried.
    static func sticker(payload: StickerPayload) -> OutgoingDraft {
        OutgoingDraft(type: .sticker, sticker: payload)
    }

    /// 位置草稿：基础三字段与旧协议完全一致，其余元数据按需附带。
    /// SDK Core 会把它们写进 LocationElem，旧客户端忽略未知字段。
    static func location(
        description: String,
        latitude: Double,
        longitude: Double,
        name: String = "",
        address: String = "",
        horizontalAccuracy: Double = 0,
        coordinateSystem: String = CoordinateSystem.wgs84,
        locationType: String = "static"
    ) -> OutgoingDraft {
        OutgoingDraft(
            type: .location,
            description: description,
            longitude: longitude,
            latitude: latitude,
            locationName: name.isEmpty ? nil : name,
            locationAddress: address.isEmpty ? nil : address,
            coordinateSystem: CoordinateSystem.normalize(coordinateSystem) ?? CoordinateSystem.wgs84,
            horizontalAccuracy: horizontalAccuracy > 0 ? horizontalAccuracy : nil,
            locationType: locationType == "live" ? "live" : "static"
        )
    }

    /// Local draft corresponding to AIM contentType, used when send result only has ids.
    var contentTypeValue: Int {
        switch type {
        case .text: return ContentTypes.text
        case .atText: return ContentTypes.atText
        case .image: return ContentTypes.picture
        case .video: return ContentTypes.video
        case .sound: return ContentTypes.voice
        case .file: return ContentTypes.file
        case .location: return ContentTypes.location
        case .quote: return ContentTypes.quote
        case .sticker, .custom: return ContentTypes.custom
        }
    }

    /// 仅用于发送结果缺少 content 时的本地预览文本，不作为服务端消息内容。
    var localContentPreview: String {
        if type == .sticker, let sticker,
           let data = try? JSONEncoder().encode(sticker),
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        if type == .custom, let customData { return customData }
        return text ?? fileName ?? ""
    }

    private enum CodingKeys: String, CodingKey {
        case type, text, mentions, path, fileName, duration, videoType, snapshotPath, description, longitude, latitude, quoteMessage, customData, customExtension, customDescription, sticker
        case locationName, locationAddress, coordinateSystem, horizontalAccuracy, locationType
    }
}

/// 用于把“被引用的消息 JSON”原样带进发送草稿，不做二次建模。
struct JSONValueBox: Encodable, Sendable {
    let value: Any

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let v = value as? String { try container.encode(v) }
        else if let v = value as? Int64 { try container.encode(v) }
        else if let v = value as? Int { try container.encode(v) }
        else if let v = value as? Double { try container.encode(v) }
        else if let v = value as? Bool { try container.encode(v) }
        else if let v = value as? [String: Any] {
            try container.encode(v.mapValues { JSONValueBox(value: $0) })
        } else if let v = value as? [Any] {
            try container.encode(v.map { JSONValueBox(value: $0) })
        } else {
            try container.encodeNil()
        }
    }
}

// MARK: - 二维码 / 邀请（im.*Invite 系列）

/// `Invite`：邀请凭证的元数据。明文 token 不在其中，只在创建/刷新时返回一次。
struct SDKInvite: Decodable, Sendable {
    let id: Int64
    let inviteType: Int
    let inviteTypeName: String
    let targetID: String
    let expireAt: Int64
    let usageLimit: Int
    let usageCount: Int
    let approvalRequired: Bool
    let status: Int
    let statusName: String
    let createdAt: Int64
    let updatedAt: Int64

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        id = c.int64("id", "inviteID", "inviteId")
        inviteType = c.int("inviteType", "invite_type")
        inviteTypeName = c.string("inviteTypeName", "invite_type_name")
        targetID = c.string("targetID", "targetId", "target_id")
        expireAt = c.int64("expireAt", "expire_at")
        usageLimit = c.int("usageLimit", "usage_limit")
        usageCount = c.int("usageCount", "usage_count")
        approvalRequired = c.bool("approvalRequired", "approval_required")
        status = c.int("status")
        statusName = c.string("statusName", "status_name")
        createdAt = c.int64("createdAt", "created_at")
        updatedAt = c.int64("updatedAt", "updated_at")
    }
}

/// 创建/刷新邀请的结果：`token` + 完整邀请链接 `uri`。
struct SDKInviteCreate: Decodable, Sendable {
    let token: String
    let uri: String
    let invite: SDKInvite?
    let reused: Bool
    let revokedOld: Int

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        token = c.string("token")
        uri = c.string("uri", "url", "inviteUrl")
        invite = c.first(SDKInvite.self, ["invite"])
        reused = c.bool("reused")
        revokedOld = c.int("revokedOld", "revoked_old")
    }
}

struct SDKInviteUserProfile: Decodable, Sendable {
    let userID: String
    let nickname: String
    let faceURL: String

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        userID = c.string("userID", "userId", "user_id")
        nickname = c.string("nickname", "nickName")
        faceURL = c.string("faceURL", "faceUrl", "face_url")
    }
}

struct SDKInviteGroupProfile: Decodable, Sendable {
    let groupID: String
    let groupName: String
    let faceURL: String
    let notification: String
    let introduction: String
    let ownerUserID: String
    let memberCount: Int
    let status: Int
    let needVerification: Int

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        groupID = c.string("groupID", "groupId", "group_id")
        groupName = c.string("groupName", "group_name")
        faceURL = c.string("faceURL", "faceUrl", "face_url")
        notification = c.string("notification")
        introduction = c.string("introduction")
        ownerUserID = c.string("ownerUserID", "ownerUserId", "owner_user_id")
        memberCount = c.int("memberCount", "member_count")
        status = c.int("status")
        needVerification = c.int("needVerification", "need_verification")
    }
}

/// `im.resolveInvite` 的结果：只带公开资料，不含成员列表。
struct SDKResolvedInvite: Decodable, Sendable {
    let inviteType: Int
    let inviteTypeName: String
    let inviteStatus: Int
    let targetID: String
    let user: SDKInviteUserProfile?
    let group: SDKInviteGroupProfile?
    let approvalRequired: Bool
    let expireAt: Int64
    let usageLimit: Int
    let remainingUses: Int

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        inviteType = c.int("inviteType", "invite_type")
        inviteTypeName = c.string("inviteTypeName", "invite_type_name")
        inviteStatus = c.int("inviteStatus", "invite_status")
        targetID = c.string("targetID", "targetId", "target_id")
        user = c.first(SDKInviteUserProfile.self, ["user"])
        group = c.first(SDKInviteGroupProfile.self, ["group"])
        approvalRequired = c.bool("approvalRequired", "approval_required")
        expireAt = c.int64("expireAt", "expire_at")
        usageLimit = c.int("usageLimit", "usage_limit")
        remainingUses = c.int("remainingUses", "remaining_uses")
    }
}

struct SDKInviteAcceptFriend: Decodable, Sendable {
    let status: String
    let targetUserID: String
    let needApproval: Bool

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        status = c.string("status")
        targetUserID = c.string("targetUserID", "targetUserId", "target_user_id")
        needApproval = c.bool("needApproval", "need_approval")
    }
}

struct SDKInviteAcceptGroup: Decodable, Sendable {
    let status: String
    let groupID: String
    let needApproval: Bool

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        status = c.string("status")
        groupID = c.string("groupID", "groupId", "group_id")
        needApproval = c.bool("needApproval", "need_approval")
    }
}

struct SDKInviteRebate: Decodable, Sendable {
    let revoked: Bool

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        revoked = c.bool("revoked")
    }
}

struct SDKInviteList: Decodable, Sendable {
    let total: Int64
    let list: [SDKInvite]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: AnyKey.self)
        total = c.int64("total")
        list = c.first([SDKInvite].self, ["list", "invites"]) ?? []
    }
}

// MARK: - 事件

struct AimEvent: Sendable, Equatable {
    var type: String
    var key: String = ""
    var category: String = ""
    var handle: String = ""
    var at: Int64 = 0
    var payloadJSON: Data?

    var payload: [String: Any] {
        guard let payloadJSON,
              let obj = try? JSONSerialization.jsonObject(with: payloadJSON) as? [String: Any] else { return [:] }
        return obj
    }
}
