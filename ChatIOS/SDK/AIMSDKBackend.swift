#if canImport(AIMSDK)
import AIMSDK
import Foundation

/// 真实 AIM SDK 后端：Swift 门面 `AIMSDK` + Go Core 的 C ABI 统一协议（aim.v1）。
///
/// 这里只做「协议方法 → App 模型」的翻译，不在 Swift 侧重写 IM 业务逻辑：
/// 会话、消息、好友、群组、通话状态全部由 Go Core 负责，本地数据库也由 Core 管理
/// （`dataDir/aim/accounts/<LocalAccountID>/`），Swift 侧不碰消息表结构。
final class AIMSDKBackend: AIMBackend, @unchecked Sendable {
    let isLinked = true
    var availabilityNote: String? { nil }

    private var client: AIMClient?
    private var mediaEngine: AIMMediaEngine?
    private var eventTask: Task<Void, Never>?

    private let stream: AsyncStream<AimEvent>
    private let continuation: AsyncStream<AimEvent>.Continuation

    init() {
        var cont: AsyncStream<AimEvent>.Continuation!
        stream = AsyncStream(bufferingPolicy: .bufferingNewest(512)) { cont = $0 }
        continuation = cont
    }

    var mediaRoom: AnyObject? { mediaEngine?.room }

    // MARK: - 生命周期

    func open(server: ServerConfig, deviceID: String, platformID: Int32, dataDir: URL) async throws {
        await close()
        let config = AIMConfig(
            apiURL: server.apiBaseURL,
            wsURL: server.webSocketURL,
            platformID: platformID,
            systemType: AppConfig.systemType,
            deviceID: deviceID,
            dataDir: dataDir.path,
            logLevel: 2,
            logToStdout: false,
            engine: "remote",
            // 无条件注入内置根证书：Debug 包用明文连内网时它不生效，
            // Release 走 HTTPS/WSS 时必须能校验 AIM 私有 CA（系统 CA + 私有 CA 同时在信任池）。
            tlsCaPem: AppConfig.bundledRootCAPem
        )
        do {
            let created = try await AIMClient(config: config)
            // LiveKit 媒体引擎：`sdk/` 里的 vendored AIMSDK 已补 `public init()`（PATCH-01），
            // 因此这里可以真正把媒体平面挂到 Go Core 上。
            let engine = AIMMediaEngine()
            created.setMediaEngine(engine)
            created.installLifecycle()
            client = created
            mediaEngine = engine
            startEventBridge(created)
        } catch let e as AIMError {
            throw map(e)
        } catch {
            throw AimError(kind: .sdk, message: error.localizedDescription)
        }
    }

    func close() async {
        eventTask?.cancel()
        eventTask = nil
        if let client {
            await client.close()
        }
        client = nil
        mediaEngine = nil
    }

    func installLifecycle() {
        client?.installLifecycle()
    }

    func login(userID: String, token: String) async throws {
        try await run { client in
            _ = try await client.login(userID: userID, token: token)
        }
    }

    func logout() async throws {
        try await run { client in try await client.logout() }
    }

    func setToken(_ token: String, expiresAtMs: Int64) async throws {
        try await run { client in try await client.setToken(token, expiresAt: expiresAtMs) }
    }

    func status() async throws -> SDKStatus {
        try await callObject("client.status").decoded()
    }

    func selfIdentity() async throws -> SDKIdentity {
        try await callObject("user.self").decoded()
    }

    // MARK: - 会话与消息

    func conversations() async throws -> [SDKConversation] {
        try await callList("im.conversations", [:], keys: ["conversations"])
    }

    func history(conversationID: String, startClientMsgID: String, count: Int) async throws -> MessagePage {
        let obj = try await callObject("im.history", [
            "conversationID": conversationID,
            "startClientMsgID": startClientMsgID,
            "count": count,
        ])
        let list = (obj["messageList"] as? [Any]) ?? (obj["messages"] as? [Any]) ?? []
        let messages: [ChatMessage] = list.compactMap { element in
            guard let dict = element as? [String: Any] else { return nil }
            return ChatMessage(json: dict)
        }
        let isEnd = (obj["isEnd"] as? Bool) ?? (obj["is_end"] as? Bool) ?? (list.isEmpty)
        let cursor = (obj["nextCursor"] as? String) ?? (messages.first?.clientMsgID ?? "")
        return MessagePage(messages: messages, isEnd: isEnd, nextCursor: cursor)
    }

    /// 在本地已持久化的聊天记录里检索。
    ///
    /// 实现口径与 Android `MessageRepository.searchHistory` 一致：`im.history` 读的是 Core 本地
    /// 消息表（`GetAdvancedHistoryMessageList`），因此按游标向上翻页、在客户端过滤即可，
    /// 全程离线、也不假称服务端全文搜索。扫描上限 `maxScan` 防止大群聊一次翻完整库。
    func searchHistory(conversationID: String,
                       keyword: String,
                       filter: HistoryFilter = .all,
                       maxScan: Int = 300) async throws -> [ChatMessage] {
        guard !conversationID.isEmpty else { return [] }
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)

        var collected: [ChatMessage] = []
        var cursor = ""
        var scanned = 0
        while scanned < maxScan {
            let page = try await history(conversationID: conversationID, startClientMsgID: cursor, count: 50)
            if page.messages.isEmpty { break }
            collected.append(contentsOf: page.messages)
            scanned += page.messages.count
            let next = page.nextCursor.isEmpty ? (page.messages.first?.clientMsgID ?? "") : page.nextCursor
            if page.isEnd || next.isEmpty || next == cursor { break }
            cursor = next
        }

        var seen = Set<String>()
        let matched = collected
            .reversed()
            .filter { seen.insert($0.id).inserted }
            .filter { $0.matches(filter) }
            .filter { trimmed.isEmpty || $0.searchableText.localizedCaseInsensitiveContains(trimmed) }
        return Array(matched.prefix(200))
    }

    func sendText(recvID: String, groupID: String, text: String) async throws -> ChatMessage {
        var args: [String: Any] = ["text": text]
        if !groupID.isEmpty { args["groupID"] = groupID } else { args["recvID"] = recvID }
        // im.sendText 只支持单聊；群聊文本走 im.sendMessage 草稿，避免伪造能力。
        if !groupID.isEmpty {
            return try await sendMessage(.text(text), recvID: "", groupID: groupID)
        }
        let data = try await callRaw("im.sendText", args)
        return try decodeSentMessage(data, draft: .text(text), recvID: recvID, groupID: groupID)
    }

    func sendMessage(_ draft: OutgoingDraft, recvID: String, groupID: String) async throws -> ChatMessage {
        let message = try encodeToDictionary(draft)
        var args: [String: Any] = ["message": message]
        if !groupID.isEmpty { args["groupID"] = groupID } else { args["recvID"] = recvID }
        let data = try await callRaw("im.sendMessage", args)
        return try decodeSentMessage(data, draft: draft, recvID: recvID, groupID: groupID)
    }

    func revokeMessage(conversationID: String, clientMsgID: String) async throws {
        try await callOK("im.revokeMessage", ["conversationID": conversationID, "clientMsgID": clientMsgID])
    }

    func markConversationRead(conversationID: String) async throws {
        try await callOK("im.markConversationRead", ["conversationID": conversationID])
    }

    func setConversation(conversationID: String, isPinned: Bool?, recvMsgOpt: Int32?) async throws {
        var args: [String: Any] = ["conversationID": conversationID]
        if let isPinned { args["isPinned"] = isPinned }
        if let recvMsgOpt { args["recvMsgOpt"] = Int(recvMsgOpt) }
        try await callOK("im.setConversation", args)
    }

    func setConversationDraft(conversationID: String, text: String) async throws {
        try await callOK("im.setConversationDraft", ["conversationID": conversationID, "draftText": text])
    }

    func clearConversation(conversationID: String) async throws {
        try await callOK("im.clearConversation", ["conversationID": conversationID])
    }

    func uploadFile(path: String, name: String, contentType: String) async throws -> UploadedMedia {
        let obj = try await callObject("im.uploadFile", ["path": path, "name": name, "contentType": contentType])
        let url = (obj["url"] as? String) ?? (obj["fileURL"] as? String) ?? (obj["fileUrl"] as? String) ?? ""
        guard !url.isEmpty else {
            throw AimError(kind: .decode, message: "上传接口未返回 URL")
        }
        return UploadedMedia(
            url: url,
            name: (obj["name"] as? String) ?? name,
            size: (obj["size"] as? NSNumber)?.int64Value ?? 0,
            mime: (obj["mime"] as? String) ?? contentType
        )
    }

    // MARK: - 账户中心（SDK auth.* / /auth 设备、设置、扫码）

    /// 当前账号登录过的设备。协议字段是 snake_case，这里翻译成 App 的 `AimDevice`。
    func devices() async throws -> [AimDevice] {
        let obj = try await callObject("auth.devices")
        let raw = (obj["devices"] as? [Any]) ?? []
        return raw.compactMap { element -> AimDevice? in
            guard let d = element as? [String: Any],
                  let deviceID = (d["device_id"] as? String) ?? (d["deviceID"] as? String),
                  !deviceID.isEmpty else { return nil }
            return AimDevice(
                deviceID: deviceID,
                deviceType: d["device_type"] as? String ?? "",
                deviceName: d["device_name"] as? String ?? "",
                platform: d["platform"] as? String ?? "",
                lastActiveAt: d["last_active_at"] as? String ?? "",
                status: d["status"] as? String ?? "",
                isCurrent: d["is_current"] as? Bool ?? false,
                lastLoginAt: d["last_login_at"] as? String ?? "",
                firstLoginAt: d["first_login_at"] as? String ?? "",
                osVersion: d["os_version"] as? String ?? "",
                appVersion: d["app_version"] as? String ?? ""
            )
        }
    }

    /// 设备登录事件的补偿查询；`sinceMs` 为 0 表示不设下界。
    func deviceEvents(sinceMs: Int64) async throws -> [AimDeviceEvent] {
        let obj = try await callObject("auth.deviceEvents", ["sinceMs": sinceMs])
        let raw = (obj["events"] as? [Any]) ?? []
        return raw.compactMap { element -> AimDeviceEvent? in
            guard let d = element as? [String: Any],
                  let eventID = (d["eventID"] as? String) ?? (d["event_id"] as? String) else { return nil }
            return AimDeviceEvent(
                eventID: eventID,
                action: d["action"] as? String ?? "",
                deviceID: (d["device_id"] as? String) ?? "",
                deviceType: d["device_type"] as? String ?? "",
                deviceName: d["device_name"] as? String ?? "",
                platform: d["platform"] as? String ?? "",
                timestamp: (d["timestamp"] as? NSNumber)?.int64Value ?? 0
            )
        }
    }

    /// 剔除指定设备：该设备会话与 Token 立即失效。
    func revokeDevice(_ deviceID: String) async throws {
        try await callOK("auth.revokeDevice", ["deviceID": deviceID])
    }

    /// 下线除本机外的其它设备，返回被撤销的设备数。
    func revokeOtherDevices() async throws -> Int {
        let obj = try await callObject("auth.revokeOtherDevices")
        return (obj["revokedDevices"] as? NSNumber)?.intValue
            ?? (obj["revoked_devices"] as? NSNumber)?.intValue ?? 0
    }

    /// 撤销当前账号全部设备的会话（含本机），返回被撤销的会话数。
    func logoutAllDevices() async throws -> Int {
        let obj = try await callObject("auth.logoutAll")
        return (obj["revokedSessions"] as? NSNumber)?.intValue
            ?? (obj["revoked_sessions"] as? NSNumber)?.intValue ?? 0
    }

    /// 读取多端同步设置；从未写入过时 `values` 为空。
    func userSettings() async throws -> AimUserSettingsDoc {
        let obj = try await callObject("auth.getSettings")
        return AimUserSettingsDoc(
            version: (obj["version"] as? NSNumber)?.intValue ?? 0,
            updatedAt: (obj["updated_at"] as? NSNumber)?.int64Value ?? 0,
            values: (obj["values"] as? [String: Any]) ?? [:]
        )
    }

    /// 上传多端同步设置，返回服务端文档（含统一 updated_at）。
    func saveUserSettings(_ values: [String: Any]) async throws -> AimUserSettingsDoc {
        guard !values.isEmpty else { throw AimError(kind: .sdk, message: "没有可同步的设置项") }
        let obj = try await callObject("auth.saveSettings", ["values": values])
        return AimUserSettingsDoc(
            version: (obj["version"] as? NSNumber)?.intValue ?? 0,
            updatedAt: (obj["updated_at"] as? NSNumber)?.int64Value ?? 0,
            values: (obj["values"] as? [String: Any]) ?? [:]
        )
    }

    /// 扫码：校验二维码票据，返回待授权的目标设备信息（不自动登录）。
    func scanQrLogin(ticket: String) async throws -> QrLoginTarget {
        let obj = try await callObject("auth.qrScan", ["ticket": ticket, "qrCode": ticket])
        let expiresAt = obj["expires_at"] as? String ?? ""
        return QrLoginTarget(
            qrLoginID: obj["qr_login_id"] as? String ?? "",
            status: obj["status"] as? String ?? "",
            deviceType: obj["device_type"] as? String ?? "",
            deviceName: obj["device_name"] as? String ?? "",
            platform: obj["platform"] as? String ?? "",
            requestedAt: obj["created_at"] as? String ?? "",
            expiresIn: Self.secondsUntil(expiresAt)
        )
    }

    /// 确认或拒绝一次扫码登录，返回服务端最新状态。
    func confirmQrLogin(qrLoginID: String, approve: Bool) async throws -> String {
        let obj = try await callObject("auth.qrConfirm", ["qrLoginID": qrLoginID, "approve": approve])
        return obj["status"] as? String ?? ""
    }

    /// 服务端只给绝对时间 `expires_at`（不返回 expires_in），按剩余秒数换算。
    private static func secondsUntil(_ iso: String) -> Int64 {
        guard !iso.isEmpty else { return 0 }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = formatter.date(from: iso) ?? {
            let plain = ISO8601DateFormatter()
            return plain.date(from: iso)
        }()
        guard let date else { return 0 }
        return max(0, Int64(date.timeIntervalSinceNow.rounded()))
    }

    // MARK: - 用户

    func usersInfo(ids: [String]) async throws -> [AimUser] {
        guard !ids.isEmpty else { return [] }
        let obj = try await callObject("user.getUsersInfo", ["userIDs": ids])
        let raw = (obj["usersInfo"] as? [Any]) ?? (obj["users"] as? [Any]) ?? []
        return raw.compactMap { element -> AimUser? in
            guard let dict = element as? [String: Any],
                  let data = try? JSONSerialization.data(withJSONObject: dict),
                  let info = try? JSONDecoder().decode(SDKUserInfo.self, from: data),
                  !info.userID.isEmpty else { return nil }
            return AimUser(userID: info.userID, nickname: info.nickname, faceURL: info.faceURL,
                           createTime: info.createTime, userName: info.userName)
        }
    }

    func updateSelfInfo(nickname: String, faceURL: String) async throws {
        try await callOK("user.updateSelfInfo", ["nickname": nickname, "faceURL": faceURL])
    }

    // MARK: - 公开用户名

    func myUserName() async throws -> SDKUserNameState {
        try await callObject("user.getUserName").decoded()
    }

    func setUserName(_ userName: String) async throws -> SDKUserNameState {
        try await callObject("user.setUserName", ["userName": userName]).decoded()
    }

    func checkUserName(_ userName: String) async throws -> SDKUserNameCheck {
        try await callObject("user.checkUserName", ["userName": userName]).decoded()
    }

    func searchUser(byUserName userName: String) async throws -> AimUser? {
        let obj = try await callObject("user.searchByUserName", ["userName": userName])
        guard (obj["found"] as? Bool) == true,
              let dict = obj["user"] as? [String: Any],
              let data = try? JSONSerialization.data(withJSONObject: dict),
              let info = try? JSONDecoder().decode(SDKUserInfo.self, from: data),
              !info.userID.isEmpty else { return nil }
        return AimUser(userID: info.userID, nickname: info.nickname, faceURL: info.faceURL,
                       createTime: info.createTime, userName: info.userName)
    }

    // MARK: - 好友 / 黑名单

    func friends() async throws -> [Friend] {
        let list: [SDKFriend] = try await callList("im.friends", [:], keys: ["friends"])
        return list.filter { !$0.userID.isEmpty }.map {
            Friend(friendUserID: $0.userID, nickname: $0.nickname, faceURL: $0.faceURL,
                   remark: $0.remark, isPinned: $0.isPinned, ex: $0.ex, createTime: $0.createTime)
        }
    }

    func friendApplications() async throws -> [FriendRequest] {
        let list: [SDKFriendApplication] = try await callList("im.friendApplications", [:],
                                                              keys: ["friendApplications", "applications"])
        return list.filter { !$0.fromUserID.isEmpty }.map {
            FriendRequest(fromUserID: $0.fromUserID, toUserID: $0.toUserID, nickname: $0.nickname,
                          faceURL: $0.faceURL, reqMsg: $0.reqMsg, handleResult: $0.handleResult,
                          createTime: $0.createTime)
        }
    }

    func addFriend(userID: String, message: String) async throws {
        try await callOK("im.addFriend", ["toUserID": userID, "reqMsg": message])
    }

    func respondFriendApplication(fromUserID: String, accept: Bool, message: String) async throws {
        try await callOK("im.respondFriendApplication",
                         ["fromUserID": fromUserID, "accept": accept, "handleMsg": message])
    }

    func deleteFriend(userID: String) async throws {
        try await callOK("im.deleteFriend", ["friendUserID": userID])
    }

    func updateFriend(userID: String, remark: String?) async throws {
        var args: [String: Any] = ["friendUserID": userID]
        if let remark { args["remark"] = remark }
        try await callOK("im.updateFriend", args)
    }

    func blacklist() async throws -> [Friend] {
        let list: [SDKFriend] = try await callList("im.blacklist", [:], keys: ["blacklist", "blacks"])
        return list.filter { !$0.userID.isEmpty }.map {
            Friend(friendUserID: $0.userID, nickname: $0.nickname, faceURL: $0.faceURL,
                   remark: $0.remark, isPinned: $0.isPinned, ex: $0.ex, createTime: $0.createTime)
        }
    }

    func addBlack(userID: String) async throws {
        try await callOK("im.addBlack", ["blackUserID": userID, "ex": ""])
    }

    func removeBlack(userID: String) async throws {
        try await callOK("im.removeBlack", ["blackUserID": userID])
    }

    // MARK: - 群组

    func groups() async throws -> [GroupInfo] {
        let list: [SDKGroupInfo] = try await callList("im.groups", [:], keys: ["groups"])
        return list.filter { !$0.groupID.isEmpty }.map(Self.convert)
    }

    func groupsInfo(ids: [String]) async throws -> [GroupInfo] {
        guard !ids.isEmpty else { return [] }
        let list: [SDKGroupInfo] = try await callList("im.groupsInfo", ["groupIDs": ids],
                                                      keys: ["groupInfos", "groups"])
        return list.filter { !$0.groupID.isEmpty }.map(Self.convert)
    }

    func groupMembers(groupID: String) async throws -> [GroupMember] {
        let list: [SDKGroupMember] = try await callList("im.groupMembers",
                                                        ["groupID": groupID, "filter": 0, "offset": 0, "count": 500],
                                                        keys: ["members", "groupMembers"])
        return list.filter { !$0.userID.isEmpty }.map {
            GroupMember(groupID: $0.groupID.isEmpty ? groupID : $0.groupID, userID: $0.userID,
                        nickname: $0.nickname, faceURL: $0.faceURL, roleLevel: $0.roleLevel,
                        joinTime: $0.joinTime, muteEndTime: $0.muteEndTime)
        }
    }

    func createGroup(name: String, memberIDs: [String]) async throws -> GroupInfo {
        let obj = try await callObject("im.createGroup", ["groupName": name, "memberUserIDs": memberIDs])
        let payload = (obj["groupInfo"] as? [String: Any]) ?? obj
        let data = try JSONSerialization.data(withJSONObject: payload)
        guard let info = try? JSONDecoder().decode(SDKGroupInfo.self, from: data), !info.groupID.isEmpty else {
            throw AimError(kind: .decode, message: "创建群聊未返回群资料")
        }
        return Self.convert(info)
    }

    func updateGroup(groupID: String, name: String?, faceURL: String?, introduction: String?, notification: String?) async throws {
        var args: [String: Any] = ["groupID": groupID]
        if let name { args["groupName"] = name }
        if let faceURL { args["faceURL"] = faceURL }
        if let introduction { args["introduction"] = introduction }
        if let notification { args["notification"] = notification }
        try await callOK("im.updateGroup", args)
    }

    func inviteGroupMembers(groupID: String, userIDs: [String], reason: String) async throws {
        try await callOK("im.inviteGroupMembers", ["groupID": groupID, "userIDs": userIDs, "reason": reason])
    }

    func kickGroupMember(groupID: String, userID: String, reason: String) async throws {
        try await callOK("im.kickGroupMember", ["groupID": groupID, "userID": userID, "reason": reason])
    }

    func quitGroup(groupID: String) async throws {
        try await callOK("im.quitGroup", ["groupID": groupID])
    }

    func dismissGroup(groupID: String) async throws {
        try await callOK("im.dismissGroup", ["groupID": groupID])
    }

    func setGroupMemberRole(groupID: String, userID: String, roleLevel: Int32) async throws {
        try await callOK("im.setGroupMemberRole", ["groupID": groupID, "userID": userID, "roleLevel": Int(roleLevel)])
    }

    func transferGroupOwner(groupID: String, newOwnerID: String) async throws {
        try await callOK("im.transferGroupOwner", ["groupID": groupID, "newOwnerUserID": newOwnerID])
    }

    // MARK: - 二维码 / 邀请

    func createFriendInvite() async throws -> SDKInviteCreate {
        try await upsertInvite("im.createFriendInvite", [:])
    }

    func refreshFriendInvite() async throws -> SDKInviteCreate {
        try await upsertInvite("im.refreshFriendInvite", [:])
    }

    func createGroupInvite(groupID: String, expireSeconds: Int64, usageLimit: Int, approvalRequired: Bool) async throws -> SDKInviteCreate {
        var args: [String: Any] = [
            "groupID": groupID,
            "usageLimit": usageLimit,
            "approvalRequired": approvalRequired,
        ]
        // expireSeconds <= 0 表示永久有效；只传有限值，交由 Core 决定 expireAt。
        if expireSeconds > 0 { args["expireSeconds"] = Int(expireSeconds) }
        return try await upsertInvite("im.createGroupInvite", args)
    }

    func resolveInvite(_ tokenOrURI: String) async throws -> SDKResolvedInvite {
        let obj = try await callObject("im.resolveInvite", ["token": tokenOrURI])
        return try obj.decoded()
    }

    func acceptFriendInvite(_ tokenOrURI: String, reqMsg: String) async throws -> SDKInviteAcceptFriend {
        var args: [String: Any] = ["token": tokenOrURI]
        if !reqMsg.isEmpty { args["reqMsg"] = reqMsg }
        let obj = try await callObject("im.acceptFriendInvite", args)
        return try obj.decoded()
    }

    func acceptGroupInvite(_ tokenOrURI: String, reqMsg: String) async throws -> SDKInviteAcceptGroup {
        var args: [String: Any] = ["token": tokenOrURI]
        if !reqMsg.isEmpty { args["reqMsg"] = reqMsg }
        let obj = try await callObject("im.acceptGroupInvite", args)
        return try obj.decoded()
    }

    func revokeInvite(inviteID: Int64) async throws -> Bool {
        let obj = try await callObject("im.revokeInvite", ["inviteID": inviteID])
        let result: SDKInviteRebate = try obj.decoded()
        return result.revoked
    }

    func inviteList(page: Int, pageSize: Int, inviteType: Int?, status: Int?) async throws -> SDKInviteList {
        var args: [String: Any] = ["page": page, "pageSize": pageSize]
        if let inviteType { args["inviteType"] = inviteType }
        if let status { args["status"] = status }
        let obj = try await callObject("im.getInviteList", args)
        return try obj.decoded()
    }

    /// 创建/刷新邀请：返回体里 `token`、`uri` 与 `invite` 三部分都要解析，
    /// 缺 `token` 时视为 Core 版本不支持（旧包），直接报错而不是返回空二维码。
    private func upsertInvite(_ method: String, _ args: [String: Any]) async throws -> SDKInviteCreate {
        let obj = try await callObject(method, args)
        let result: SDKInviteCreate = try obj.decoded()
        guard !result.token.isEmpty else {
            throw AimError(kind: .sdk, message: "邀请创建结果缺少 token，请升级 AIM SDK 产物")
        }
        return result
    }

    // MARK: - 单聊通话

    func startCall(calleeID: String, video: Bool) async throws -> CallSnapshot {
        let obj = try await callObject("rtc.startCall", ["calleeID": calleeID, "callType": video ? 2 : 1])
        return try obj.decoded()
    }

    func acceptCall(callID: String) async throws -> CallSnapshot {
        try await callObject("rtc.acceptCall", ["callID": callID]).decoded()
    }

    func rejectCall(callID: String, reason: String) async throws -> CallSnapshot {
        try await callObject("rtc.rejectCall", ["callID": callID, "reason": reason]).decoded()
    }

    func cancelCall(callID: String) async throws -> CallSnapshot {
        try await callObject("rtc.cancelCall", ["callID": callID]).decoded()
    }

    func endCall(callID: String, reason: String) async throws -> CallSnapshot {
        try await callObject("rtc.endCall", ["callID": callID, "reason": reason]).decoded()
    }

    func callState(callID: String) async throws -> CallSnapshot {
        try await callObject("rtc.getState", ["callID": callID]).decoded()
    }

    func activeCall() async throws -> CallSnapshot? {
        let data = try await callRaw("rtc.activeCall", [:])
        guard !data.isEmpty, let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
        if obj is NSNull { return nil }
        guard let dict = obj as? [String: Any], !dict.isEmpty else { return nil }
        if (dict["callID"] as? String ?? "").isEmpty { return nil }
        let normalized = try JSONSerialization.data(withJSONObject: dict)
        return try JSONDecoder().decode(CallSnapshot.self, from: normalized)
    }

    func incomingCalls() async throws -> [CallSnapshot] {
        try await callList("rtc.incomingCalls", [:], keys: ["calls"])
    }

    func callParticipants() async throws -> [ParticipantSnapshot] {
        try await callList("rtc.participants", [:], keys: ["participants"])
    }

    // MARK: - 群通话

    func startGroupCall(groupID: String, invite: [String], video: Bool) async throws -> GroupCallSnapshot {
        let obj = try await callObject("rtc.group.start",
                                       ["groupID": groupID, "inviteUserIDs": invite, "callType": video ? 2 : 1])
        return try obj.decoded()
    }

    func acceptGroupCall(callID: String) async throws -> GroupCallSnapshot {
        try await callObject("rtc.group.accept", ["callID": callID]).decoded()
    }

    func joinGroupCall(callID: String) async throws -> GroupCallSnapshot {
        try await callObject("rtc.group.join", ["callID": callID]).decoded()
    }

    func leaveGroupCall(callID: String, reason: String) async throws -> GroupCallSnapshot {
        try await callObject("rtc.group.leave", ["callID": callID, "reason": reason]).decoded()
    }

    func endGroupCall(callID: String) async throws -> GroupCallSnapshot {
        try await callObject("rtc.group.end", ["callID": callID]).decoded()
    }

    func activeGroupCall() async throws -> GroupCallSnapshot? {
        let data = try await callRaw("rtc.group.active", [:])
        guard !data.isEmpty, let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
        if obj is NSNull { return nil }
        guard let dict = obj as? [String: Any], !dict.isEmpty else { return nil }
        if (dict["callID"] as? String ?? "").isEmpty { return nil }
        let normalized = try JSONSerialization.data(withJSONObject: dict)
        return try JSONDecoder().decode(GroupCallSnapshot.self, from: normalized)
    }

    func groupCallParticipants(callID: String) async throws -> [GroupCallParticipant] {
        try await callList("rtc.group.participants", ["callID": callID], keys: ["participants"])
    }

    func inviteToGroupCall(callID: String, userIDs: [String]) async throws -> [String] {
        let data = try await callRaw("rtc.group.invite", ["callID": callID, "userIDs": userIDs])
        if let arr = try? JSONSerialization.jsonObject(with: data) as? [String] { return arr }
        return []
    }

    // MARK: - 媒体控制

    func setMicrophone(_ enabled: Bool) async throws { try await callOK("rtc.media.microphone", ["enabled": enabled]) }
    func setCamera(_ enabled: Bool) async throws { try await callOK("rtc.media.camera", ["enabled": enabled]) }
    func setSpeaker(_ enabled: Bool) async throws { try await callOK("rtc.media.speaker", ["enabled": enabled]) }
    func switchCamera() async throws { try await callOK("rtc.media.switchCamera", [:]) }
    func setVideoQuality(_ quality: String) async throws { try await callOK("rtc.media.videoQuality", ["quality": quality]) }

    // MARK: - 事件

    func events() -> AsyncStream<AimEvent> { stream }

    private func startEventBridge(_ client: AIMClient) {
        eventTask?.cancel()
        let continuation = self.continuation
        eventTask = Task {
            for await event in client.events() {
                continuation.yield(AimEvent(
                    type: event.type,
                    key: event.key,
                    category: event.category,
                    handle: event.handle,
                    at: event.at,
                    payloadJSON: event.payloadJSON
                ))
            }
        }
    }

    // MARK: - 调用基础设施

    private struct OkResult: Decodable { let ok: Bool? }

    private func requireClient() throws -> AIMClient {
        guard let client else { throw AimError.state("AIM SDK 尚未初始化") }
        return client
    }

    private func run(_ body: (AIMClient) async throws -> Void) async throws {
        let client = try requireClient()
        do {
            try await body(client)
        } catch let e as AIMError {
            throw map(e)
        } catch {
            throw AimError(kind: .sdk, message: error.localizedDescription)
        }
    }

    private func callRaw(_ method: String, _ args: [String: Any]) async throws -> Data {
        let client = try requireClient()
        do {
            return try await client.core.callRaw(method, args: args)
        } catch let e as AIMError {
            throw map(e)
        } catch {
            throw AimError(kind: .sdk, message: error.localizedDescription)
        }
    }

    private func callObject(_ method: String, _ args: [String: Any] = [:]) async throws -> [String: Any] {
        let data = try await callRaw(method, args)
        guard !data.isEmpty else { return [:] }
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { return obj }
        return [:]
    }

    private func callOK(_ method: String, _ args: [String: Any] = [:]) async throws {
        let data = try await callRaw(method, args)
        guard !data.isEmpty else { return }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        if let ok = obj["ok"] as? Bool, ok == false {
            throw AimError(kind: .sdk, message: (obj["error"] as? String) ?? "\(method) 返回失败")
        }
    }

    private func callList<T: Decodable>(_ method: String, _ args: [String: Any], keys: [String]) async throws -> [T] {
        let data = try await callRaw(method, args)
        guard !data.isEmpty else { return [] }
        let object = try? JSONSerialization.jsonObject(with: data)
        let elements: [Any]
        if let arr = object as? [Any] {
            elements = arr
        } else if let dict = object as? [String: Any] {
            var picked: [Any] = []
            for key in keys {
                if let arr = dict[key] as? [Any] { picked = arr; break }
            }
            if picked.isEmpty {
                picked = dict.values.compactMap { $0 as? [Any] }.first ?? []
            }
            elements = picked
        } else {
            elements = []
        }
        return elements.compactMap { element in
            guard JSONSerialization.isValidJSONObject(element),
                  let elementData = try? JSONSerialization.data(withJSONObject: element) else { return nil }
            return try? JSONDecoder().decode(T.self, from: elementData)
        }
    }

    /// 解析发送结果。
    ///
    /// Go Core 的 `im.sendMessage` 返回运行时的 id 字段（clientMsgID/serverMsgID/seq）并追加
    /// `status=sent`；有些实现只回 id，不重复回 content。此时用「本地草稿 + 服务端 id」补全
    /// 展示所需字段——这不是伪造服务端数据，只是把刚发出的内容与返回的 id 对齐。
    private func decodeSentMessage(_ data: Data, draft: OutgoingDraft?, recvID: String, groupID: String) throws -> ChatMessage {
        let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if let message = ChatMessage(json: dict) { return message }

        let clientMsgID = (dict["clientMsgID"] as? String) ?? (dict["client_msg_id"] as? String) ?? ""
        let serverMsgID = (dict["serverMsgID"] as? String) ?? (dict["server_msg_id"] as? String) ?? ""
        guard !clientMsgID.isEmpty || !serverMsgID.isEmpty else {
            throw AimError(kind: .decode, message: "发送结果无法解析")
        }

        var message = ChatMessage(clientMsgID: clientMsgID)
        message.serverMsgID = serverMsgID
        message.recvID = recvID
        message.groupID = groupID
        message.sessionType = groupID.isEmpty ? 1 : 3
        message.sendTime = (dict["sendTime"] as? NSNumber)?.int64Value
            ?? Int64(Date().timeIntervalSince1970 * 1000)
        message.seq = (dict["seq"] as? NSNumber)?.int64Value ?? 0
        message.status = MessageStatus.sent
        if let draft {
            message.contentType = draft.contentTypeValue
            message.content = draft.localContentPreview
        }
        return message
    }

    private func encodeToDictionary<T: Encodable>(_ value: T) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        guard let dict = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AimError(kind: .decode, message: "消息草稿编码失败")
        }
        return dict
    }

    private func map(_ error: AIMError) -> AimError {
        let kind: AimError.Kind
        switch error.kind {
        case "network": kind = .network
        case "not_logged_in", "not_initialized", "closed": kind = .auth
        case "invalid_argument", "rtc_invalid_args": kind = .state
        default: kind = .sdk
        }
        return AimError(code: error.code, kind: kind, message: error.message, retryable: error.retryable)
    }

    private static func convert(_ info: SDKGroupInfo) -> GroupInfo {
        GroupInfo(groupID: info.groupID, groupName: info.groupName, faceURL: info.faceURL,
                  ownerUserID: info.ownerUserID, memberCount: info.memberCount,
                  introduction: info.introduction, notification: info.notification,
                  createTime: info.createTime, groupType: info.groupType, status: info.status)
    }
}

private extension Dictionary where Key == String, Value == Any {
    func decoded<T: Decodable>() throws -> T {
        let data = try JSONSerialization.data(withJSONObject: self)
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw AimError(kind: .decode, message: "SDK 返回结构解析失败：\(error.localizedDescription)")
        }
    }
}

#endif
