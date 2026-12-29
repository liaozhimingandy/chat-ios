import Foundation

/// 会话列表的业务状态。
@MainActor
final class ConversationsViewModel: ObservableObject {
    @Published private(set) var items: [ConversationItem] = []
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?
    @Published var searchText: String = ""

    private weak var env: AppEnvironment?
    private var backend: AIMBackend { env?.auth.backend ?? SDKAvailability.makeBackend() }
    private var friends: [String: Friend] = [:]
    private var groups: [String: GroupInfo] = [:]
    private var loadGeneration = 0
    private var reloadTask: Task<Void, Never>?

    init() {}

    func bind(_ env: AppEnvironment) {
        self.env = env
    }

    var me: String { env?.auth.session?.userID ?? "" }

    var filtered: [ConversationItem] {
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !keyword.isEmpty else { return items }
        return items.filter {
            $0.title.lowercased().contains(keyword) || $0.preview.lowercased().contains(keyword)
        }
    }

    func load() async {
        guard let env, env.auth.phase == .signedIn else { return }
        loadGeneration += 1
        let generation = loadGeneration
        let uid = me
        if items.isEmpty { isLoading = true }
        do {
            // 第 1 阶段：先只取本机会话列表并立即渲染，不等好友/群资料 RPC。
            let raw = try await backend.conversations()
            guard generation == loadGeneration, me == uid else { return }
            let mapped = raw.compactMap(map(conversation:))
                .sorted { lhs, rhs in
                    if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
                    if lhs.previewTime != rhs.previewTime { return lhs.previewTime > rhs.previewTime }
                    return lhs.title.localizedCompare(rhs.title) == .orderedAscending
                }
            items = mapped
            isLoading = false
            errorMessage = nil

            // 第 2 阶段：好友/群资料异步补齐，只重算标题/头像，不阻塞首屏操作。
            async let friendsResult: [Friend]? = try? backend.friends()
            async let groupsResult: [GroupInfo]? = try? backend.groups()
            let (friendList, groupList) = await (friendsResult, groupsResult)
            guard generation == loadGeneration, me == uid else { return }
            var profilesChanged = false
            if let friendList {
                friends = Dictionary(uniqueKeysWithValues: friendList.map { ($0.friendUserID, $0) })
                profilesChanged = true
            }
            if let groupList {
                groups = Dictionary(uniqueKeysWithValues: groupList.map { ($0.groupID, $0) })
                profilesChanged = true
            }
            if profilesChanged {
                // 重新用新资料计算标题/头像；沿用当前 items 的本地未读等状态。
                let refreshed = raw.compactMap(map(conversation:))
                    .sorted { lhs, rhs in
                        if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
                        if lhs.previewTime != rhs.previewTime { return lhs.previewTime > rhs.previewTime }
                        return lhs.title.localizedCompare(rhs.title) == .orderedAscending
                    }
                if !refreshed.isEmpty || items.isEmpty { items = refreshed }
            }
            await env.refreshBadges()
        } catch {
            guard generation == loadGeneration, me == uid else { return }
            isLoading = false
            let aim = error.asAimError
            if items.isEmpty { errorMessage = aim.displayMessage }
            if aim.isAuthFailure {
                env.auth.handleAuthFailure("登录状态已失效，请重新登录")
            }
        }
    }

    /// 事件触发的刷新合并/防抖：同步期间高频到达的 conversation/session 事件不应反复整表请求。
    func scheduleReload() {
        reloadTask?.cancel()
        reloadTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 220_000_000)
            guard !Task.isCancelled else { return }
            await self?.load()
        }
    }

    private func map(conversation raw: SDKConversation) -> ConversationItem? {
        guard !raw.conversationID.isEmpty else { return nil }
        let isGroup = ConversationIDs.isGroup(raw.conversationID)
        let groupID = isGroup ? ConversationIDs.groupID(of: raw.conversationID) : ""
        let peer = isGroup ? "" : ConversationIDs.peer(of: raw.conversationID, me: me)

        var title = raw.showName
        var avatar = raw.faceURL
        if isGroup {
            if let info = groups[groupID] {
                if !info.groupName.isEmpty { title = info.groupName }
                if !info.faceURL.isEmpty { avatar = info.faceURL }
            }
            if title.isEmpty { title = "群聊" }
        } else {
            if let friend = friends[peer] {
                title = friend.displayName
                if !friend.faceURL.isEmpty { avatar = friend.faceURL }
            }
            if title.isEmpty { title = peer }
        }

        return ConversationItem(
            conversationID: raw.conversationID,
            isGroup: isGroup,
            peerID: peer,
            title: title,
            faceURL: avatar,
            unreadCount: max(0, raw.unreadCount),
            isPinned: raw.isPinned,
            isMuted: raw.recvMsgOpt == 2,
            draft: raw.draftText,
            preview: Self.preview(raw.latestMsg),
            previewTime: raw.latestMsgSendTime,
            failed: false,
            dissolved: raw.groupType > 0,
            manualUnread: false,
            isSystem: raw.isSystem,
            groupAtType: raw.groupAtType
        )
    }

    /// 会话摘要：latestMsg 可能是纯文本，也可能是 JSON 载荷。
    /// 纯字符串计算，不碰 @MainActor 状态，所以显式 nonisolated：
    /// 单测在非隔离上下文里也能直接调用。
    nonisolated static func preview(_ latest: String) -> String {
        let raw = latest.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return "" }
        if let obj = MessageContent.parseObject(raw) {
            if obj["pictureElem"] != nil { return "[图片]" }
            if obj["videoElem"] != nil { return "[视频]" }
            if obj["soundElem"] != nil { return "[语音]" }
            if obj["fileElem"] != nil { return "[文件]" }
            if obj["locationElem"] != nil { return "[位置]" }
            if obj["mergeElem"] != nil { return "[聊天记录]" }
            if obj["callRecordElem"] != nil { return "[通话]" }
            if let text = obj["content"] as? String, !text.isEmpty { return text }
            if let text = obj["text"] as? String, !text.isEmpty { return text }
            return "[消息]"
        }
        return MessageContent.decodeUTF8(raw).replacingOccurrences(of: "\n", with: " ")
    }

    // MARK: - 会话操作

    func markRead(_ item: ConversationItem) async {
        guard let env else { return }
        do {
            try await backend.markConversationRead(conversationID: item.conversationID)
            if let idx = items.firstIndex(where: { $0.conversationID == item.conversationID }) {
                items[idx].unreadCount = 0
                items[idx].groupAtType = 0
            }
            await env.refreshBadges()
        } catch {
            errorMessage = error.asAimError.displayMessage
        }
    }

    func togglePin(_ item: ConversationItem) async {
        do {
            try await backend.setConversation(conversationID: item.conversationID, isPinned: !item.isPinned, recvMsgOpt: nil)
            await load()
        } catch {
            errorMessage = error.asAimError.displayMessage
        }
    }

    func toggleMute(_ item: ConversationItem) async {
        do {
            try await backend.setConversation(conversationID: item.conversationID, isPinned: nil,
                                              recvMsgOpt: item.isMuted ? 0 : 2)
            await load()
        } catch {
            errorMessage = error.asAimError.displayMessage
        }
    }

    func delete(_ item: ConversationItem) async {
        do {
            try await backend.clearConversation(conversationID: item.conversationID)
            items.removeAll { $0.conversationID == item.conversationID }
            await load()
        } catch {
            errorMessage = error.asAimError.displayMessage
        }
    }

    /// 收到新消息后局部更新，避免整表闪烁；同时更新未读。
    func applyIncoming(_ message: ChatMessage) {
        let conversationID = ConversationIDResolver.resolve(message: message, me: me)
        guard !conversationID.isEmpty else { return }
        if let idx = items.firstIndex(where: { $0.conversationID == conversationID }) {
            items[idx].preview = message.preview
            items[idx].previewTime = message.sendTime
            items[idx].unreadCount += 1
            if message.sendID != me && message.body.mentions(userID: me) {
                items[idx].groupAtType = message.isGroup ? (message.body.containsAtAll ? 2 : 1) : items[idx].groupAtType
            }
            let updated = items[idx]
            items.remove(at: idx)
            items.insert(updated, at: 0)
        } else {
            Task { await load() }
        }
    }

    func clearError() { errorMessage = nil }
}

/// 会话页导航目标。
struct ChatTarget: Hashable {
    var conversationID: String
    var title: String
    var isGroup: Bool
    var peerID: String = ""
    var groupID: String = ""

    static func direct(peer: String, title: String, me: String) -> ChatTarget {
        ChatTarget(conversationID: ConversationIDs.direct(me, peer), title: title, isGroup: false, peerID: peer)
    }

    static func group(id: String, title: String) -> ChatTarget {
        ChatTarget(conversationID: ConversationIDs.group(id), title: title, isGroup: true, groupID: id)
    }

    static func from(conversation item: ConversationItem) -> ChatTarget {
        ChatTarget(conversationID: item.conversationID, title: item.title, isGroup: item.isGroup,
                   peerID: item.peerID, groupID: item.isGroup ? ConversationIDs.groupID(of: item.conversationID) : "")
    }
}
