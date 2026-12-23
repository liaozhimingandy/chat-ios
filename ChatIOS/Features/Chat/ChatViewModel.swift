import Foundation

/// 聊天页状态与动作。
///
/// 可靠性约定（与 Android 端一致的 Outbox 语义，具体重发由 Go Core 负责）：
/// - 点击发送立即上屏（status = sending），不阻塞 UI；
/// - 失败的消息保留在列表里，可手动重试；
/// - 历史消息按游标分页，加载中不重复插入。
@MainActor
final class ChatViewModel: ObservableObject {
    @Published private(set) var messages: [ChatMessage] = []
    @Published private(set) var isLoadingInitial = false
    @Published private(set) var isLoadingOlder = false
    @Published private(set) var isAtEnd = false
    @Published var errorMessage: String?
    @Published var draftText = ""
    @Published var quoted: ChatMessage?
    @Published private(set) var groupInfo: GroupInfo?
    @Published private(set) var members: [GroupMember] = []
    @Published private(set) var peerName: String = ""
    /// 从搜索结果跳转过来时短暂高亮的消息 id。
    @Published private(set) var highlightID: String?
    /// 多选态：进入后点击消息是勾选而不是其他操作。
    @Published private(set) var isSelecting = false
    @Published private(set) var selectedIDs: Set<String> = []

    let target: ChatTarget
    private weak var env: AppEnvironment?
    private var oldestCursor = ""
    private var didLoadOnce = false

    init(target: ChatTarget) {
        self.target = target
    }

    var me: String { env?.auth.session?.userID ?? "" }
    private var backend: AIMBackend { env?.auth.backend ?? SDKAvailability.makeBackend() }

    var title: String {
        if target.isGroup { return groupInfo?.displayName ?? (target.title.isEmpty ? "群聊" : target.title) }
        return target.title.isEmpty ? target.peerID : target.title
    }

    var subtitle: String {
        guard target.isGroup else { return "" }
        let count = groupInfo?.memberCount ?? members.count
        return count > 0 ? "\(count) 人" : ""
    }

    var memberNames: [String] {
        members.map { $0.displayName }
    }

    func bind(_ env: AppEnvironment) {
        self.env = env
    }

    // MARK: - 加载

    func loadIfNeeded() async {
        guard !didLoadOnce else { return }
        didLoadOnce = true
        await reload()
    }

    func reload() async {
        isLoadingInitial = true
        defer { isLoadingInitial = false }
        errorMessage = nil
        do {
            let page = try await backend.history(conversationID: target.conversationID, startClientMsgID: "", count: 40)
            messages = page.messages.sorted { $0.sendTime < $1.sendTime }
            oldestCursor = messages.first?.clientMsgID ?? ""
            isAtEnd = page.isEnd || page.messages.isEmpty
            await markRead()
            if target.isGroup { await loadGroupInfo() }
            await loadPeerNamesIfNeeded()
        } catch {
            let aim = error.asAimError
            errorMessage = aim.displayMessage
            if aim.isAuthFailure { env?.auth.handleAuthFailure("登录状态已失效，请重新登录") }
        }
    }

    func loadOlder() async {
        guard !isAtEnd, !isLoadingOlder, !oldestCursor.isEmpty else { return }
        isLoadingOlder = true
        defer { isLoadingOlder = false }
        do {
            let page = try await backend.history(conversationID: target.conversationID,
                                                 startClientMsgID: oldestCursor, count: 30)
            let existing = Set(messages.map { $0.id })
            let older = page.messages.filter { !existing.contains($0.id) }.sorted { $0.sendTime < $1.sendTime }
            messages.insert(contentsOf: older, at: 0)
            oldestCursor = messages.first?.clientMsgID ?? oldestCursor
            isAtEnd = page.isEnd || older.isEmpty
        } catch {
            errorMessage = error.asAimError.displayMessage
        }
    }

    private func loadGroupInfo() async {
        do {
            let infos = try await backend.groupsInfo(ids: [target.groupID])
            groupInfo = infos.first
            members = try await backend.groupMembers(groupID: target.groupID)
        } catch {
            // 群资料失败不影响聊天主流程，标题回退到会话标题。
        }
    }

    private func loadPeerNamesIfNeeded() async {
        guard !target.isGroup, !target.peerID.isEmpty else { return }
        peerName = target.title
        if let users = try? await backend.usersInfo(ids: [target.peerID]), let user = users.first {
            peerName = user.displayName
        }
    }

    // MARK: - 发送

    func sendText() async {
        let text = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        draftText = ""
        let quote = quoted
        quoted = nil
        await appendOptimistic(text: text, quoting: quote)
    }

    private func appendOptimistic(text: String, quoting: ChatMessage?) async {
        let clientMsgID = "local-\(UUID().uuidString.lowercased())"
        let optimistic = ChatMessage(
            clientMsgID: clientMsgID,
            sendID: me,
            recvID: target.isGroup ? "" : target.peerID,
            groupID: target.groupID,
            sessionType: target.isGroup ? 3 : 1,
            contentType: ContentTypes.text,
            content: text,
            sendTime: Int64(Date().timeIntervalSince1970 * 1000),
            status: MessageStatus.sending,
            senderNickname: env?.auth.session?.nickname ?? "",
            senderFaceURL: env?.auth.session?.faceURL ?? ""
        )
        messages.append(optimistic)
        await publish(draft: .text(text), localID: clientMsgID, quoted: quoting)
    }

    func sendMedia(_ draft: OutgoingDraft, localPreview: ChatMessage) async {
        var preview = localPreview
        preview.clientMsgID = "local-\(UUID().uuidString.lowercased())"
        preview.sendID = me
        preview.sendTime = Int64(Date().timeIntervalSince1970 * 1000)
        preview.status = MessageStatus.sending
        preview.sessionType = target.isGroup ? 3 : 1
        messages.append(preview)
        await publish(draft: draft, localID: preview.clientMsgID, quoted: nil)
    }

    private func publish(draft: OutgoingDraft, localID: String, quoted: ChatMessage?) async {
        do {
            var payload = draft
            if let quoted {
                payload = OutgoingDraft.quote(text: draft.text ?? "", quotedMessage: Self.quotePayload(quoted))
                messages.removeAll { $0.clientMsgID == localID }
            }
            let sent = try await backend.sendMessage(payload,
                                                     recvID: target.isGroup ? "" : target.peerID,
                                                     groupID: target.groupID)
            if let idx = messages.firstIndex(where: { $0.clientMsgID == localID }) {
                messages[idx] = sent
            } else if !messages.contains(where: { $0.id == sent.id }) {
                messages.append(sent)
            }
            errorMessage = nil
        } catch {
            if let idx = messages.firstIndex(where: { $0.clientMsgID == localID }) {
                messages[idx].status = MessageStatus.failed
            }
            errorMessage = error.asAimError.displayMessage
        }
    }

    /// 引用消息需要把原始消息结构原样带给服务端，不能自己拼一段文本冒充引用。
    private static func quotePayload(_ message: ChatMessage) -> [String: Any] {
        [
            "clientMsgID": message.clientMsgID,
            "serverMsgID": message.serverMsgID,
            "sendID": message.sendID,
            "recvID": message.recvID,
            "groupID": message.groupID,
            "contentType": message.contentType,
            "content": message.content,
            "senderNickname": message.senderNickname,
            "sendTime": message.sendTime,
        ]
    }

    func retry(_ message: ChatMessage) async {
        guard message.status == MessageStatus.failed else { return }
        messages.removeAll { $0.clientMsgID == message.clientMsgID }
        if case .text(let text) = message.body {
            await appendOptimistic(text: text, quoting: nil)
        } else {
            errorMessage = "该消息类型暂不支持重新发送，请重新选择文件"
        }
    }

    // MARK: - 消息操作

    func revoke(_ message: ChatMessage) async {
        guard !message.clientMsgID.isEmpty else {
            errorMessage = "该消息缺少本地标识，无法撤回"
            return
        }
        do {
            try await backend.revokeMessage(conversationID: target.conversationID, clientMsgID: message.clientMsgID)
            if let idx = messages.firstIndex(where: { $0.id == message.id }) {
                messages[idx].contentType = ContentTypes.revokeNotification
                messages[idx].content = ""
            }
        } catch {
            errorMessage = error.asAimError.displayMessage
        }
    }

    /// 删除：本地移除 + 清空服务端该会话（服务端无“删除单条”接口时不伪造）。
    func deleteLocally(_ message: ChatMessage) {
        messages.removeAll { $0.id == message.id }
    }

    func copyText(_ message: ChatMessage) -> String {
        message.preview
    }

    func forward(_ message: ChatMessage, to destination: ChatTarget) async {
        let result = await forward([message], to: destination)
        if result.sent > 0, let env { env.toast = "已转发给 \(destination.title)" }
        if result.failed > 0 && result.sent == 0 {
            errorMessage = "转发失败：当前只支持转发文本消息，图片/文件需要服务端提供消息转发接口"
        }
    }

    /// 批量转发（多选）。返回成功/失败条数，失败的多为图片、文件等暂不支持转发的内容。
    @discardableResult
    func forward(_ messages: [ChatMessage], to destination: ChatTarget) async -> (sent: Int, failed: Int) {
        var sent = 0
        var failed = 0
        for message in messages {
            guard case .text(let text) = message.body else {
                failed += 1
                continue
            }
            do {
                _ = try await backend.sendMessage(.text(text),
                                                  recvID: destination.isGroup ? "" : destination.peerID,
                                                  groupID: destination.groupID)
                sent += 1
            } catch {
                failed += 1
                if sent == 0 { errorMessage = error.asAimError.displayMessage }
            }
        }
        return (sent, failed)
    }

    // MARK: - 多选

    var selectedMessages: [ChatMessage] {
        messages.filter { selectedIDs.contains($0.id) }
    }

    func beginSelection(with message: ChatMessage) {
        isSelecting = true
        selectedIDs = [message.id]
    }

    func toggleSelection(_ message: ChatMessage) {
        guard isSelecting else { return }
        if selectedIDs.contains(message.id) {
            selectedIDs.remove(message.id)
        } else {
            selectedIDs.insert(message.id)
        }
        if selectedIDs.isEmpty { isSelecting = false }
    }

    func endSelection() {
        isSelecting = false
        selectedIDs = []
    }

    /// 批量转发已选消息，结束后退出多选态。
    func forwardSelected(to destination: ChatTarget) async {
        let list = selectedMessages
        guard !list.isEmpty else { return }
        endSelection()
        let result = await forward(list, to: destination)
        if result.sent > 0, let env { env.toast = "已转发 \(result.sent) 条给 \(destination.title)" }
        if result.failed > 0 {
            errorMessage = "\(result.failed) 条消息暂不支持转发（当前仅支持文本）"
        }
    }

    /// 批量删除（仅本机列表移除；服务端无单条删除接口，不伪造）。
    func deleteSelected() {
        let ids = selectedIDs
        guard !ids.isEmpty else { return }
        messages.removeAll { ids.contains($0.id) }
        endSelection()
    }

    // MARK: - 搜索结果定位

    /// 跳到某条消息：必要时向上翻页直到把它加载进列表，然后短暂高亮。
    func focusOn(_ message: ChatMessage) async {
        if !messages.contains(where: { $0.id == message.id }) {
            var pages = 0
            while !messages.contains(where: { $0.id == message.id }), !isAtEnd, pages < 40 {
                let firstID = messages.first?.id
                await loadOlder()
                if messages.first?.id == firstID { break }
                pages += 1
            }
        }
        guard messages.contains(where: { $0.id == message.id }) else {
            errorMessage = "这条消息还没同步到本机，请先在聊天中向上加载更多消息后再搜索"
            return
        }
        let focusID = message.id
        highlightID = focusID
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if self?.highlightID == focusID { self?.highlightID = nil }
        }
    }

    func markRead() async {
        try? await backend.markConversationRead(conversationID: target.conversationID)
        await env?.refreshBadges()
    }

    func saveDraft() async {
        let text = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        try? await backend.setConversationDraft(conversationID: target.conversationID, text: text)
    }

    // MARK: - 实时更新

    func applyIncoming(_ message: ChatMessage) {
        let conversationID = ConversationIDResolver.resolve(message: message, me: me)
        guard conversationID == target.conversationID else { return }
        if messages.contains(where: { $0.id == message.id }) { return }
        messages.append(message)
        if message.sendID != me { Task { await markRead() } }
    }

    func applySendUpdate(_ message: ChatMessage) {
        guard message.recvID == target.peerID || message.groupID == target.groupID else { return }
        if let idx = messages.firstIndex(where: { $0.clientMsgID == message.clientMsgID || $0.id == message.id }) {
            messages[idx] = message
        }
    }

    // MARK: - 通话

    func peerDisplayName() -> String {
        if target.isGroup { return title }
        if !peerName.isEmpty { return peerName }
        if let member = members.first(where: { $0.userID == target.peerID }) { return member.displayName }
        return title
    }
}
