import Foundation

/// 未链接 AIM SDK 二进制时的后端实现。
///
/// 设计原则：**不伪造任何数据**。所有业务调用都抛出 `unsupported`，界面据此展示
/// “SDK 未链接”的明确状态，而不是用 Mock 数据把功能伪装成可用。
final class AIMUnavailableBackend: AIMBackend, @unchecked Sendable {
    let isLinked = false
    let availabilityNote: String? = SDKAvailability.note

    private func fail(_ api: String) -> AimError {
        .closed("AIM SDK 未链接，\(api) 不可用。请在 macOS 上生成 libaim_sdk 后用 project-sdk.yml 构建。")
    }

    func open(server: ServerConfig, deviceID: String, platformID: Int32, dataDir: URL) async throws {
        throw fail("SDK 初始化")
    }

    func close() async {}
    func installLifecycle() {}

    func login(userID: String, token: String) async throws { throw fail("登录") }
    func logout() async throws { throw fail("登出") }
    func setToken(_ token: String, expiresAtMs: Int64) async throws { throw fail("Token 更新") }
    func status() async throws -> SDKStatus { throw fail("状态查询") }
    func selfIdentity() async throws -> SDKIdentity { throw fail("身份查询") }

    func conversations() async throws -> [SDKConversation] { throw fail("会话列表") }
    func history(conversationID: String, startClientMsgID: String, count: Int) async throws -> MessagePage {
        throw fail("历史消息")
    }
    func searchHistory(conversationID: String, keyword: String, filter: HistoryFilter,
                       maxScan: Int) async throws -> [ChatMessage] {
        throw fail("聊天记录搜索")
    }
    func sendText(recvID: String, groupID: String, text: String) async throws -> ChatMessage { throw fail("发送消息") }
    func sendMessage(_ draft: OutgoingDraft, recvID: String, groupID: String) async throws -> ChatMessage {
        throw fail("发送消息")
    }
    func revokeMessage(conversationID: String, clientMsgID: String) async throws { throw fail("撤回消息") }
    func markConversationRead(conversationID: String) async throws { throw fail("已读标记") }
    func setConversation(conversationID: String, isPinned: Bool?, recvMsgOpt: Int32?) async throws {
        throw fail("会话设置")
    }
    func setConversationDraft(conversationID: String, text: String) async throws { throw fail("草稿保存") }
    func clearConversation(conversationID: String) async throws { throw fail("清空会话") }
    func uploadFile(path: String, name: String, contentType: String) async throws -> UploadedMedia { throw fail("文件上传") }

    // 账户中心（未链接 SDK 时明确报不支持，不返回假设备/假二维码）
    func devices() async throws -> [AimDevice] { throw fail("设备列表") }
    func deviceEvents(sinceMs: Int64) async throws -> [AimDeviceEvent] { throw fail("设备事件") }
    func revokeDevice(_ deviceID: String) async throws { throw fail("剔除设备") }
    func revokeOtherDevices() async throws -> Int { throw fail("下线其它设备") }
    func logoutAllDevices() async throws -> Int { throw fail("下线全部设备") }
    func userSettings() async throws -> AimUserSettingsDoc { throw fail("设置同步") }
    func saveUserSettings(_ values: [String: Any]) async throws -> AimUserSettingsDoc { throw fail("设置上传") }
    func scanQrLogin(ticket: String) async throws -> QrLoginTarget { throw fail("扫码登录") }
    func confirmQrLogin(qrLoginID: String, approve: Bool) async throws -> String { throw fail("扫码确认") }

    func usersInfo(ids: [String]) async throws -> [AimUser] { throw fail("用户资料") }
    func myUserName() async throws -> SDKUserNameState { throw fail("用户名查询") }
    func setUserName(_ userName: String) async throws -> SDKUserNameState { throw fail("用户名设置") }
    func checkUserName(_ userName: String) async throws -> SDKUserNameCheck { throw fail("用户名检查") }
    func searchUser(byUserName userName: String) async throws -> AimUser? { throw fail("用户名搜索") }
    func updateSelfInfo(nickname: String, faceURL: String) async throws { throw fail("资料更新") }

    func friends() async throws -> [Friend] { throw fail("联系人") }
    func friendApplications() async throws -> [FriendRequest] { throw fail("好友申请") }
    func addFriend(userID: String, message: String) async throws { throw fail("添加好友") }
    func respondFriendApplication(fromUserID: String, accept: Bool, message: String) async throws { throw fail("处理好友申请") }
    func deleteFriend(userID: String) async throws { throw fail("删除好友") }
    func updateFriend(userID: String, remark: String?) async throws { throw fail("更新好友") }
    func blacklist() async throws -> [Friend] { throw fail("黑名单") }
    func addBlack(userID: String) async throws { throw fail("加入黑名单") }
    func removeBlack(userID: String) async throws { throw fail("移出黑名单") }

    func groups() async throws -> [GroupInfo] { throw fail("群列表") }
    func groupsInfo(ids: [String]) async throws -> [GroupInfo] { throw fail("群资料") }
    func groupMembers(groupID: String) async throws -> [GroupMember] { throw fail("群成员") }
    func createGroup(name: String, memberIDs: [String]) async throws -> GroupInfo { throw fail("创建群聊") }
    func updateGroup(groupID: String, name: String?, faceURL: String?, introduction: String?, notification: String?) async throws {
        throw fail("更新群资料")
    }
    func inviteGroupMembers(groupID: String, userIDs: [String], reason: String) async throws { throw fail("邀请成员") }
    func kickGroupMember(groupID: String, userID: String, reason: String) async throws { throw fail("移除成员") }
    func quitGroup(groupID: String) async throws { throw fail("退出群聊") }
    func dismissGroup(groupID: String) async throws { throw fail("解散群聊") }
    func setGroupMemberRole(groupID: String, userID: String, roleLevel: Int32) async throws { throw fail("设置成员角色") }
    func transferGroupOwner(groupID: String, newOwnerID: String) async throws { throw fail("转让群主") }

    func createFriendInvite() async throws -> SDKInviteCreate { throw fail("个人二维码") }
    func refreshFriendInvite() async throws -> SDKInviteCreate { throw fail("刷新个人二维码") }
    func createGroupInvite(groupID: String, expireSeconds: Int64, usageLimit: Int, approvalRequired: Bool) async throws -> SDKInviteCreate {
        throw fail("群二维码")
    }
    func resolveInvite(_ tokenOrURI: String) async throws -> SDKResolvedInvite { throw fail("解析邀请") }
    func acceptFriendInvite(_ tokenOrURI: String, reqMsg: String) async throws -> SDKInviteAcceptFriend { throw fail("接受好友邀请") }
    func acceptGroupInvite(_ tokenOrURI: String, reqMsg: String) async throws -> SDKInviteAcceptGroup { throw fail("接受群邀请") }
    func revokeInvite(inviteID: Int64) async throws -> Bool { throw fail("撤销邀请") }
    func inviteList(page: Int, pageSize: Int, inviteType: Int?, status: Int?) async throws -> SDKInviteList {
        throw fail("邀请列表")
    }

    func startCall(calleeID: String, video: Bool) async throws -> CallSnapshot { throw fail("发起通话") }
    func acceptCall(callID: String) async throws -> CallSnapshot { throw fail("接听") }
    func rejectCall(callID: String, reason: String) async throws -> CallSnapshot { throw fail("拒接") }
    func cancelCall(callID: String) async throws -> CallSnapshot { throw fail("取消通话") }
    func endCall(callID: String, reason: String) async throws -> CallSnapshot { throw fail("挂断") }
    func callState(callID: String) async throws -> CallSnapshot { throw fail("通话状态") }
    func activeCall() async throws -> CallSnapshot? { throw fail("当前通话") }
    func incomingCalls() async throws -> [CallSnapshot] { throw fail("来电") }
    func callParticipants() async throws -> [ParticipantSnapshot] { throw fail("通话成员") }

    func startGroupCall(groupID: String, invite: [String], video: Bool) async throws -> GroupCallSnapshot { throw fail("群通话") }
    func acceptGroupCall(callID: String) async throws -> GroupCallSnapshot { throw fail("接听群通话") }
    func joinGroupCall(callID: String) async throws -> GroupCallSnapshot { throw fail("加入群通话") }
    func leaveGroupCall(callID: String, reason: String) async throws -> GroupCallSnapshot { throw fail("离开群通话") }
    func endGroupCall(callID: String) async throws -> GroupCallSnapshot { throw fail("结束群通话") }
    func activeGroupCall() async throws -> GroupCallSnapshot? { throw fail("当前群通话") }
    func groupCallParticipants(callID: String) async throws -> [GroupCallParticipant] { throw fail("群通话成员") }
    func inviteToGroupCall(callID: String, userIDs: [String]) async throws -> [String] { throw fail("邀请入会") }

    func setMicrophone(_ enabled: Bool) async throws { throw fail("麦克风") }
    func setCamera(_ enabled: Bool) async throws { throw fail("摄像头") }
    func setSpeaker(_ enabled: Bool) async throws { throw fail("扬声器") }
    func switchCamera() async throws { throw fail("切换摄像头") }
    func setVideoQuality(_ quality: String) async throws { throw fail("画质设置") }

    func events() -> AsyncStream<AimEvent> {
        AsyncStream { continuation in
            continuation.finish()
        }
    }
}
