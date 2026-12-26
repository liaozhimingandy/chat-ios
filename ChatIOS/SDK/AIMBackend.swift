import Foundation

/// 一页历史消息。
struct MessagePage: Sendable {
    var messages: [ChatMessage]
    var isEnd: Bool
    var nextCursor: String

    static let empty = MessagePage(messages: [], isEnd: true, nextCursor: "")
}

/// AIM SDK 能力边界。
///
/// 所有业务页面只依赖这个协议，不直接 import AIMSDK：
/// - `AIMSDKBackend`：真实 SDK（需要 Go Core 静态库 + XCFramework/SwiftPM 链接）；
/// - `AIMUnavailableBackend`：未链接 SDK 时的显式降级实现，只返回 `.unsupported` 错误，
///   绝不返回假数据（不允许 Fake Repository / Mock API 冒充业务能力）。
protocol AIMBackend: AnyObject, Sendable {
    /// SDK 是否真正被链接进 App。
    var isLinked: Bool { get }
    /// 未链接或降级时的说明文案（展示在界面上，便于定位部署问题）。
    var availabilityNote: String? { get }

    // 生命周期
    func open(server: ServerConfig, deviceID: String, platformID: Int32, dataDir: URL) async throws
    func close() async
    func installLifecycle()
    func login(userID: String, token: String) async throws
    func logout() async throws
    func setToken(_ token: String, expiresAtMs: Int64) async throws
    func status() async throws -> SDKStatus
    func selfIdentity() async throws -> SDKIdentity

    // 会话与消息
    func conversations() async throws -> [SDKConversation]
    func history(conversationID: String, startClientMsgID: String, count: Int) async throws -> MessagePage
    /// 在本地已持久化的聊天记录里检索（不走服务端全文搜索）。
    ///
    /// Core 的 `im.history` 读的是 SDK 自己维护的本地消息表，因此这里按游标向上翻页、
    /// 在客户端过滤关键词即可做到离线检索，不需要联网也不需要服务端提供搜索接口。
    func searchHistory(conversationID: String, keyword: String, filter: HistoryFilter, maxScan: Int) async throws -> [ChatMessage]
    func sendText(recvID: String, groupID: String, text: String) async throws -> ChatMessage
    func sendMessage(_ draft: OutgoingDraft, recvID: String, groupID: String) async throws -> ChatMessage
    func revokeMessage(conversationID: String, clientMsgID: String) async throws
    func markConversationRead(conversationID: String) async throws
    func setConversation(conversationID: String, isPinned: Bool?, recvMsgOpt: Int32?) async throws
    func setConversationDraft(conversationID: String, text: String) async throws
    func clearConversation(conversationID: String) async throws
    func uploadFile(path: String, name: String, contentType: String) async throws -> UploadedMedia

    // 账户中心（SDK `auth.*`：/auth 设备、多端设置、扫码授权）
    //
    // 与「换取 Token」分开：exchange/refresh 发生在还没有 AIM Token 的时候，仍由端上引导流程负责；
    // 已经登录之后的设备管理、设置同步、扫码登录确认一律走 SDK，端上不再自己拼 /auth 请求。
    func devices() async throws -> [AimDevice]
    func deviceEvents(sinceMs: Int64) async throws -> [AimDeviceEvent]
    func revokeDevice(_ deviceID: String) async throws
    func revokeOtherDevices() async throws -> Int
    func logoutAllDevices() async throws -> Int
    func userSettings() async throws -> AimUserSettingsDoc
    func saveUserSettings(_ values: [String: Any]) async throws -> AimUserSettingsDoc
    func scanQrLogin(ticket: String) async throws -> QrLoginTarget
    func confirmQrLogin(qrLoginID: String, approve: Bool) async throws -> String

    // 用户
    func usersInfo(ids: [String]) async throws -> [AimUser]
    func updateSelfInfo(nickname: String, faceURL: String) async throws

    // 公开用户名（user_name）：可空、全局唯一、大小写不敏感。
    // 唯一性/格式/保留字全部由 SDK Core + Server 判定，客户端只做交互辅助。
    func myUserName() async throws -> SDKUserNameState
    func setUserName(_ userName: String) async throws -> SDKUserNameState
    func checkUserName(_ userName: String) async throws -> SDKUserNameCheck
    func searchUser(byUserName userName: String) async throws -> AimUser?

    // 好友 / 黑名单
    func friends() async throws -> [Friend]
    func friendApplications() async throws -> [FriendRequest]
    func addFriend(userID: String, message: String) async throws
    func respondFriendApplication(fromUserID: String, accept: Bool, message: String) async throws
    func deleteFriend(userID: String) async throws
    func updateFriend(userID: String, remark: String?) async throws
    func blacklist() async throws -> [Friend]
    func addBlack(userID: String) async throws
    func removeBlack(userID: String) async throws

    // 群组
    func groups() async throws -> [GroupInfo]
    func groupsInfo(ids: [String]) async throws -> [GroupInfo]
    func groupMembers(groupID: String) async throws -> [GroupMember]
    func createGroup(name: String, memberIDs: [String]) async throws -> GroupInfo
    func updateGroup(groupID: String, name: String?, faceURL: String?, introduction: String?, notification: String?) async throws
    func inviteGroupMembers(groupID: String, userIDs: [String], reason: String) async throws
    func kickGroupMember(groupID: String, userID: String, reason: String) async throws
    func quitGroup(groupID: String) async throws
    func dismissGroup(groupID: String) async throws
    func setGroupMemberRole(groupID: String, userID: String, roleLevel: Int32) async throws
    func transferGroupOwner(groupID: String, newOwnerID: String) async throws

    // 二维码 / 邀请
    //
    // 邀请的业务规则（token 生成、有效期、次数、审核、撤销）全部在 SDK Core + Server，
    // 客户端只负责展示与把用户操作透传过去，不做本地判断。
    func createFriendInvite() async throws -> SDKInviteCreate
    func refreshFriendInvite() async throws -> SDKInviteCreate
    func createGroupInvite(groupID: String, expireSeconds: Int64, usageLimit: Int, approvalRequired: Bool) async throws -> SDKInviteCreate
    func resolveInvite(_ tokenOrURI: String) async throws -> SDKResolvedInvite
    func acceptFriendInvite(_ tokenOrURI: String, reqMsg: String) async throws -> SDKInviteAcceptFriend
    func acceptGroupInvite(_ tokenOrURI: String, reqMsg: String) async throws -> SDKInviteAcceptGroup
    func revokeInvite(inviteID: Int64) async throws -> Bool
    func inviteList(page: Int, pageSize: Int, inviteType: Int?, status: Int?) async throws -> SDKInviteList

    // 音视频通话
    func startCall(calleeID: String, video: Bool) async throws -> CallSnapshot
    func acceptCall(callID: String) async throws -> CallSnapshot
    func rejectCall(callID: String, reason: String) async throws -> CallSnapshot
    func cancelCall(callID: String) async throws -> CallSnapshot
    func endCall(callID: String, reason: String) async throws -> CallSnapshot
    func callState(callID: String) async throws -> CallSnapshot
    func activeCall() async throws -> CallSnapshot?
    func incomingCalls() async throws -> [CallSnapshot]
    func callParticipants() async throws -> [ParticipantSnapshot]

    // 群通话
    func startGroupCall(groupID: String, invite: [String], video: Bool) async throws -> GroupCallSnapshot
    func acceptGroupCall(callID: String) async throws -> GroupCallSnapshot
    func joinGroupCall(callID: String) async throws -> GroupCallSnapshot
    func leaveGroupCall(callID: String, reason: String) async throws -> GroupCallSnapshot
    func endGroupCall(callID: String) async throws -> GroupCallSnapshot
    func activeGroupCall() async throws -> GroupCallSnapshot?
    func groupCallParticipants(callID: String) async throws -> [GroupCallParticipant]
    func inviteToGroupCall(callID: String, userIDs: [String]) async throws -> [String]

    // 媒体控制
    func setMicrophone(_ enabled: Bool) async throws
    func setCamera(_ enabled: Bool) async throws
    func setSpeaker(_ enabled: Bool) async throws
    func switchCamera() async throws
    func setVideoQuality(_ quality: String) async throws

    /// 事件流。未链接 SDK 时返回永不结束也永不产出事件的流。
    func events() -> AsyncStream<AimEvent>

    /// 通话媒体层的房间对象（LiveKit Room），未链接时返回 nil。
    var mediaRoom: AnyObject? { get }
}

extension AIMBackend {
    var mediaRoom: AnyObject? { nil }
}

/// SDK 链接状态。
enum SDKAvailability {
    static var isLinked: Bool {
        #if canImport(AIMSDK)
        return true
        #else
        return false
        #endif
    }

    static var note: String? {
        if isLinked { return nil }
        return "当前构建未链接 AIM SDK 二进制（libaim_sdk.a / AIMCore.xcframework 需要在 macOS 上由 Go Core 产出）。"
    }

    /// 创建后端实现。
    static func makeBackend() -> AIMBackend {
        #if canImport(AIMSDK)
        return AIMSDKBackend()
        #else
        return AIMUnavailableBackend()
        #endif
    }
}
