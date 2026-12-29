import Foundation
import UIKit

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
    /// 群聊 @ 成员选择器。
    @Published var mentionPickerOpen = false
    @Published private(set) var mentionQuery = ""

    // MARK: - Sticker state
    @Published private(set) var stickerCatalog: [StickerPack] = []
    @Published private(set) var installedStickerPacks: [StickerPack] = []
    @Published private(set) var stickerFavorites: [StickerAsset] = []
    @Published private(set) var stickerRecents: [StickerAsset] = []
    @Published var stickerTab = "emoji"
    @Published var stickerActivePackID = ""
    @Published private(set) var stickerLoading = false
    @Published var stickerError: String?
    @Published private(set) var stickerPreview: StickerAsset?
    @Published private(set) var stickerPaths: [String: URL] = [:]
    @Published private(set) var stickerFailed: Set<String> = []
    @Published private(set) var stickerSending: Set<String> = []
    private var stickerLoadsInFlight = Set<String>()
    private var didLoadStickers = false
    /// 已安装包只预下载一次，避免每次打开会话都全量重下。
    private var didPrefetchStickerPacks = false

    let target: ChatTarget
    private weak var env: AppEnvironment?
    private var oldestCursor = ""
    private var didLoadOnce = false
    /// 首屏/重试/重登每次加载递增；旧请求与后台补全在挂起点之后必须校验代次与账号。
    private var loadGeneration = 0
    private var markReadInFlight = false
    private var markReadPending = false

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

    /// 只有群主/管理员（roleLevel >= 60）允许 @所有人，权限最终仍由服务端校验。
    var canMentionAll: Bool {
        guard target.isGroup, !me.isEmpty else { return false }
        return (members.first(where: { $0.userID == me })?.roleLevel ?? 0) >= 60
    }

    var mentionCandidates: [GroupMember] {
        let q = mentionQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return members.filter { member in
            guard member.userID != me, !member.userID.isEmpty else { return false }
            if q.isEmpty { return true }
            return member.displayName.lowercased().contains(q) || member.userID.lowercased().contains(q)
        }
    }

    func bind(_ env: AppEnvironment) {
        self.env = env
        Task { [weak self] in await self?.loadStickerStateIfNeeded() }
    }

    // MARK: - 加载

    func loadIfNeeded() async {
        guard !didLoadOnce else { return }
        didLoadOnce = true
        await reload()
    }

    func reload() async {
        loadGeneration += 1
        let generation = loadGeneration
        let uid = me
        isLoadingInitial = true
        errorMessage = nil
        do {
            let page = try await backend.history(conversationID: target.conversationID, startClientMsgID: "", count: 40)
            guard isCurrentLoad(generation, uid) else { return }
            // 历史请求在途时可能已有实时消息到达或收到撤回：合并而不是整表覆盖，
            // 已撤回的本地消息也不能被服务端迟到返回的旧快照“复活”。
            let existingByID = Dictionary(messages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let serverIDs = Set(page.messages.map(\.id))
            var merged = page.messages.map { server -> ChatMessage in
                if let old = existingByID[server.id], old.isRevoked, !server.isRevoked { return old }
                return server
            }
            merged.append(contentsOf: messages.filter { !serverIDs.contains($0.id) })
            messages = merged.sorted { $0.sendTime < $1.sendTime }
            oldestCursor = messages.first?.clientMsgID ?? ""
            isAtEnd = page.isEnd || page.messages.isEmpty
            // 历史首页一到就结束首屏 loading，输入框立即可用；群资料/已读/@ 定位改为后台补全。
            isLoadingInitial = false
            if target.isGroup {
                let reminderType = (try? await backend.conversations())?
                    .first(where: { $0.conversationID == target.conversationID })?.groupAtType ?? 0
                guard isCurrentLoad(generation, uid) else { return }
                Task { [weak self] in
                    guard let self, self.isCurrentLoad(generation, uid) else { return }
                    await self.loadGroupInfo(generation: generation, uid: uid)
                    guard self.isCurrentLoad(generation, uid) else { return }
                    if reminderType == 1 || reminderType == 2 || reminderType == 3 {
                        await self.locateMentionReminder(generation: generation, uid: uid)
                    }
                }
            }
            // 已读与对方昵称异步补齐，不阻塞消息展示或输入操作。
            Task { [weak self] in
                guard let self, self.isCurrentLoad(generation, uid) else { return }
                await self.markRead()
            }
            Task { [weak self] in
                guard let self, self.isCurrentLoad(generation, uid) else { return }
                await self.loadPeerNamesIfNeeded(generation: generation, uid: uid)
            }
        } catch {
            guard isCurrentLoad(generation, uid) else { return }
            isLoadingInitial = false
            let aim = error.asAimError
            errorMessage = aim.displayMessage
            if aim.isAuthFailure { env?.auth.handleAuthFailure("登录状态已失效，请重新登录") }
        }
    }

    private func isCurrentLoad(_ generation: Int, _ uid: String) -> Bool {
        generation == loadGeneration && me == uid
    }

    func loadOlder() async {
        guard !isAtEnd, !isLoadingOlder, !oldestCursor.isEmpty else { return }
        let generation = loadGeneration
        let uid = me
        let cursor = oldestCursor
        isLoadingOlder = true
        defer { isLoadingOlder = false }
        do {
            let page = try await backend.history(conversationID: target.conversationID,
                                                 startClientMsgID: cursor, count: 30)
            // 快速切换/重载后旧分页结果不能写入新会话或覆盖新游标。
            guard isCurrentLoad(generation, uid), oldestCursor == cursor || cursor.isEmpty else { return }
            let existing = Set(messages.map { $0.id })
            let older = page.messages.filter { !existing.contains($0.id) }.sorted { $0.sendTime < $1.sendTime }
            messages.insert(contentsOf: older, at: 0)
            oldestCursor = messages.first?.clientMsgID ?? cursor
            isAtEnd = page.isEnd || older.isEmpty
        } catch {
            guard isCurrentLoad(generation, uid) else { return }
            errorMessage = error.asAimError.displayMessage
        }
    }

    private func loadGroupInfo(generation: Int, uid: String) async {
        do {
            let infos = try await backend.groupsInfo(ids: [target.groupID])
            guard isCurrentLoad(generation, uid) else { return }
            groupInfo = infos.first
            let loadedMembers = try await backend.groupMembers(groupID: target.groupID)
            guard isCurrentLoad(generation, uid) else { return }
            members = loadedMembers
        } catch {
            // 群资料失败不影响聊天主流程，标题回退到会话标题。
        }
    }

    private func loadPeerNamesIfNeeded(generation: Int, uid: String) async {
        guard !target.isGroup, !target.peerID.isEmpty else { return }
        peerName = target.title
        if let users = try? await backend.usersInfo(ids: [target.peerID]), let user = users.first {
            guard isCurrentLoad(generation, uid) else { return }
            peerName = user.displayName
        }
    }

    // MARK: - 群聊 @ 提及

    /// 进入群聊时若会话带有 groupAtType（有人@我 / @所有人），定位到最后一条命中自己的 atText。
    private func locateMentionReminder(generation: Int, uid: String) async {
        func matched(_ list: [ChatMessage]) -> ChatMessage? {
            list.last { message in
                message.contentType == ContentTypes.atText && message.body.mentions(userID: uid)
            }
        }
        var targetMessage = matched(messages)
        var pages = 0
        while targetMessage == nil, !isAtEnd, pages < 5 {
            guard isCurrentLoad(generation, uid) else { return }
            let firstID = messages.first?.id
            await loadOlder()
            guard isCurrentLoad(generation, uid) else { return }
            if messages.first?.id == firstID { break }
            targetMessage = matched(messages)
            pages += 1
        }
        guard isCurrentLoad(generation, uid), let message = targetMessage else { return }
        highlightID = message.id
        env?.toast = "已定位到 @ 你的消息"
        let focusID = message.id
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if self?.highlightID == focusID { self?.highlightID = nil }
        }
    }

    /// 输入框变化时检测末尾 `@query` 触发成员选择器。
    func onDraftChanged() {
        guard target.isGroup, !isSelecting else {
            mentionPickerOpen = false
            mentionQuery = ""
            return
        }
        let ns = draftText as NSString
        let lastAt = ns.range(of: "@", options: .backwards)
        guard lastAt.location != NSNotFound else {
            mentionPickerOpen = false
            mentionQuery = ""
            return
        }
        let tail = ns.substring(from: lastAt.location + lastAt.length)
        if !tail.isEmpty, tail.rangeOfCharacter(from: .whitespacesAndNewlines) != nil {
            mentionPickerOpen = false
            mentionQuery = ""
            return
        }
        if tail.contains("@") {
            mentionPickerOpen = false
            mentionQuery = ""
            return
        }
        mentionQuery = tail
        mentionPickerOpen = true
    }

    func beginMention() {
        guard target.isGroup else { return }
        if draftText.hasSuffix("@") {
            mentionPickerOpen = true
            mentionQuery = ""
            return
        }
        draftText += "@"
        mentionPickerOpen = true
        mentionQuery = ""
    }

    func closeMentionPicker() {
        mentionPickerOpen = false
        mentionQuery = ""
    }

    func selectMention(_ member: GroupMember) {
        insertMention(displayName: member.displayName)
    }

    func selectMentionAll() {
        guard canMentionAll else {
            errorMessage = "仅群主或管理员可以使用 @所有人"
            return
        }
        insertMention(displayName: MentionTypes.allName)
    }

    private func insertMention(displayName: String) {
        let existing = Self.buildMentions(text: draftText, members: members, me: me, canMentionAll: canMentionAll)
        if existing.count >= MentionTypes.maxCount {
            errorMessage = "单条消息最多 @ \(MentionTypes.maxCount) 人"
            closeMentionPicker()
            return
        }
        let ns = draftText as NSString
        let lastAt = ns.range(of: "@", options: .backwards)
        let head: String
        if lastAt.location == NSNotFound {
            head = draftText
        } else {
            head = ns.substring(to: lastAt.location)
        }
        draftText = head + "@\(displayName) "
        closeMentionPicker()
    }

    /// 根据正文中实际出现的 `@显示名` 构建结构化 mentions（UTF-16 偏移，按位置升序，最多 10 个）。
    /// 只有正文里确实保留了 @ 段才生成 mention；编辑删除 @ 后会自然消失，不伪造提及。
    nonisolated static func buildMentions(text: String,
                                          members: [GroupMember],
                                          me: String,
                                          canMentionAll: Bool) -> [MentionElem] {
        // 按显示名长度降序匹配，避免 @张三丰 被更短的 @张三 截断。
        var candidates: [(type: String, userID: String, displayName: String)] = []
        var seenNames = Set<String>()
        for member in members where member.userID != me && !member.userID.isEmpty && !member.displayName.isEmpty {
            guard seenNames.insert(member.displayName).inserted else { continue }
            candidates.append((MentionTypes.user, member.userID, member.displayName))
        }
        if canMentionAll {
            candidates.append((MentionTypes.all, MentionTypes.allTag, MentionTypes.allName))
        }
        candidates.sort { ($0.displayName as NSString).length > ($1.displayName as NSString).length }

        let ns = text as NSString
        var result: [MentionElem] = []
        var usedTargets = Set<String>()
        var i = 0
        while i < ns.length && result.count < MentionTypes.maxCount {
            if ns.character(at: i) == 64 { // "@"
                var matched: (candidate: (type: String, userID: String, displayName: String), length: Int)?
                for candidate in candidates {
                    let needle = "@\(candidate.displayName)"
                    let len = (needle as NSString).length
                    if i + len <= ns.length {
                        let sub = ns.substring(with: NSRange(location: i, length: len))
                        if sub == needle {
                            matched = (candidate, len)
                            break
                        }
                    }
                }
                if let (candidate, len) = matched {
                    let key = candidate.type == MentionTypes.all ? MentionTypes.allTag : candidate.userID
                    if usedTargets.insert(key).inserted {
                        result.append(MentionElem(type: candidate.type,
                                                  userID: candidate.userID,
                                                  displayName: candidate.displayName,
                                                  start: i,
                                                  length: len,
                                                  order: result.count))
                    }
                    i += len
                    continue
                }
            }
            i += 1
        }
        return result
    }

    // MARK: - 发送

    func sendText() async {
        let text = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let quote = quoted
        let mentions = target.isGroup
            ? Self.buildMentions(text: text, members: members, me: me, canMentionAll: canMentionAll)
            : []
        draftText = ""
        quoted = nil
        closeMentionPicker()
        if !mentions.isEmpty {
            await appendOptimisticAtText(text: text, mentions: mentions, quoting: quote)
        } else {
            await appendOptimistic(text: text, quoting: quote)
        }
    }

    private func appendOptimisticAtText(text: String, mentions: [MentionElem], quoting: ChatMessage?) async {
        let clientMsgID = "local-\(UUID().uuidString.lowercased())"
        var atUserList: [String] = []
        for mention in mentions where !atUserList.contains(mention.userID) {
            atUserList.append(mention.userID)
        }
        var contentObj: [String: Any] = [
            "text": text,
            "mentions": mentions.map { mention -> [String: Any] in
                ["type": mention.type, "userID": mention.userID, "displayName": mention.displayName,
                 "start": mention.start, "length": mention.length, "order": mention.order]
            },
            "atUserList": atUserList,
            "atUsersInfo": mentions.map { ["atUserID": $0.userID, "groupNickname": $0.displayName] },
        ]
        if let quoting {
            contentObj["quoteMessage"] = Self.quotePayload(quoting)
        }
        let contentData = (try? JSONSerialization.data(withJSONObject: contentObj)) ?? Data()
        let content = String(data: contentData, encoding: .utf8) ?? text
        let optimistic = ChatMessage(
            clientMsgID: clientMsgID,
            sendID: me,
            recvID: target.isGroup ? "" : target.peerID,
            groupID: target.groupID,
            sessionType: target.isGroup ? 3 : 1,
            contentType: ContentTypes.atText,
            content: content,
            sendTime: Int64(Date().timeIntervalSince1970 * 1000),
            status: MessageStatus.sending,
            senderNickname: env?.auth.session?.nickname ?? "",
            senderFaceURL: env?.auth.session?.faceURL ?? ""
        )
        messages.append(optimistic)
        let draft = OutgoingDraft.atText(text: text, mentions: mentions,
                                          quotedMessage: quoting.map(Self.quotePayload))
        await publish(draft: draft, localID: clientMsgID, quoted: nil)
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

    // MARK: - 位置

    /// 发送一次真实定位结果。坐标保持 WGS84 原始值，元数据由 SDK Core 写进 LocationElem。
    func sendLocation(_ fix: LocationFix) async {
        await appendOptimisticLocation(fix.locationBody)
    }

    /// 失败重发：按消息里保存的原始坐标重发，绝不重新定位、也不重新换算坐标。
    private func resendLocation(_ body: LocationBody) async {
        await appendOptimisticLocation(body)
    }

    private func appendOptimisticLocation(_ body: LocationBody) async {
        let content = (try? JSONSerialization.data(withJSONObject: body.jsonObject))
            .flatMap { String(data: $0, encoding: .utf8) } ?? ""
        // 先渲染本地气泡（不阻塞普通聊天），再按统一发送链路发布。
        let preview = ChatMessage(clientMsgID: "", contentType: ContentTypes.location, content: content)
        let draft = OutgoingDraft.location(
            description: body.title,
            latitude: body.latitude,
            longitude: body.longitude,
            name: body.name,
            address: body.address,
            horizontalAccuracy: body.horizontalAccuracy,
            coordinateSystem: body.coordinateSystem
        )
        await sendMedia(draft, localPreview: preview)
    }

    // MARK: - Sticker actions

    private var stickerRepo: StickerRepository? { env?.stickers }

    func loadStickerStateIfNeeded() async {
        guard !didLoadStickers, stickerRepo != nil else { return }
        didLoadStickers = true
        await loadStickerState()
    }

    func loadStickerState() async {
        guard let repo = stickerRepo else { return }
        stickerLoading = true
        defer { stickerLoading = false }
        // 先吃本地目录快照：断网冷启动也能立刻渲染面板，联网后再用服务端结果覆盖。
        let snapshot = repo.loadSnapshot()
        if let snapshot, !snapshot.packs.isEmpty {
            stickerCatalog = snapshot.packs
            if installedStickerPacks.isEmpty { installedStickerPacks = snapshot.installed }
            if stickerFavorites.isEmpty { stickerFavorites = snapshot.favorites }
            if stickerRecents.isEmpty { stickerRecents = snapshot.recents }
            if stickerActivePackID.isEmpty {
                stickerActivePackID = snapshot.installed.first?.packID ?? snapshot.packs.first?.packID ?? ""
            }
        }
        do {
            let catalog = try await repo.listPacks()
            stickerCatalog = catalog.packs
            if stickerActivePackID.isEmpty || !catalog.packs.contains(where: { $0.packID == stickerActivePackID }) {
                stickerActivePackID = installedStickerPacks.first?.packID ?? catalog.packs.first?.packID ?? ""
            }
            stickerError = nil
        } catch {
            // 有快照就不打扰用户，只有完全没数据时才把错误抛到面板上。
            if stickerCatalog.isEmpty {
                stickerError = error.asAimError.displayMessage
            }
        }
        if let installed = try? await repo.installedPacks() {
            installedStickerPacks = installed.sorted { ($0.sortOrder, $0.packID) < ($1.sortOrder, $1.packID) }
            if stickerActivePackID.isEmpty { stickerActivePackID = installedStickerPacks.first?.packID ?? "" }
        }
        if let favs = try? await repo.favorites() {
            stickerFavorites = favs.map { $0.asset }
        }
        if let recent = try? await repo.recent() {
            stickerRecents = recent.map { $0.asset }
        }
        saveStickerSnapshot()
        // 已安装包整包预下载并 pin：断网时表情仍能按原样（含动图）播放。
        prefetchInstalledStickerPacks()
    }

    private func saveStickerSnapshot() {
        guard let repo = stickerRepo else { return }
        var snapshot = repo.loadSnapshot() ?? StickerRepository.StickerSnapshot()
        if !stickerCatalog.isEmpty { snapshot.packs = stickerCatalog }
        if !installedStickerPacks.isEmpty { snapshot.installed = installedStickerPacks }
        snapshot.favorites = stickerFavorites
        snapshot.recents = stickerRecents
        snapshot.savedAt = Date()
        repo.saveSnapshot(snapshot)
    }

    private func prefetchInstalledStickerPacks() {
        guard !didPrefetchStickerPacks else { return }
        didPrefetchStickerPacks = true
        let packs = installedStickerPacks
        guard !packs.isEmpty else {
            didPrefetchStickerPacks = false
            return
        }
        Task { [weak self] in
            guard let self, let repo = self.stickerRepo else { return }
            for pack in packs {
                _ = await repo.prefetchPack(pack)
            }
        }
    }

    func selectStickerTab(_ tab: String) {
        stickerTab = tab
        if (tab == "mine" || tab == "add") && installedStickerPacks.isEmpty && !stickerCatalog.isEmpty {
            stickerActivePackID = stickerCatalog.first?.packID ?? ""
        }
    }

    func selectStickerPack(_ packID: String) {
        stickerActivePackID = packID
    }

    func refreshStickerUserState() async {
        guard let repo = stickerRepo else { return }
        stickerLoading = true
        defer { stickerLoading = false }
        do {
            if let catalog = try? await repo.listPacks() { stickerCatalog = catalog.packs }
            installedStickerPacks = try await repo.installedPacks().sorted { ($0.sortOrder, $0.packID) < ($1.sortOrder, $1.packID) }
            stickerFavorites = try await repo.favorites().map { $0.asset }
            stickerRecents = try await repo.recent().map { $0.asset }
            stickerError = nil
            saveStickerSnapshot()
            prefetchInstalledStickerPacks()
        } catch {
            stickerError = error.asAimError.displayMessage
        }
    }

    private func updateInstalledFlag(_ packID: String, installed: Bool) {
        stickerCatalog = stickerCatalog.map { var p = $0; if p.packID == packID { p.installed = installed }; return p }
    }

    func addStickerPack(_ pack: StickerPack) async {
        guard let repo = stickerRepo else { return }
        do {
            try await repo.addPack(packID: pack.packID)
            updateInstalledFlag(pack.packID, installed: true)
            let installed = try await repo.installedPacks().sorted { ($0.sortOrder, $0.packID) < ($1.sortOrder, $1.packID) }
            installedStickerPacks = installed
            stickerActivePackID = pack.packID
            env?.toast = "已添加表情包「\(pack.name)」"
            stickerError = nil
            saveStickerSnapshot()
            // 新装包立刻整包预下载，后续断网也能用。
            Task { [weak self] in
                guard let self, let repo = self.stickerRepo else { return }
                _ = await repo.prefetchPack(pack)
            }
        } catch {
            stickerError = error.asAimError.displayMessage
        }
    }

    func removeStickerPack(_ pack: StickerPack) async {
        guard let repo = stickerRepo else { return }
        do {
            try await repo.removePack(packID: pack.packID)
            updateInstalledFlag(pack.packID, installed: false)
            installedStickerPacks = try await repo.installedPacks().sorted { ($0.sortOrder, $0.packID) < ($1.sortOrder, $1.packID) }
            if stickerActivePackID == pack.packID {
                stickerActivePackID = installedStickerPacks.first?.packID ?? ""
            }
            env?.toast = "已移除表情包，历史消息仍可正常显示"
            stickerError = nil
        } catch {
            stickerError = error.asAimError.displayMessage
        }
    }

    func moveStickerPack(_ packID: String, delta: Int) async {
        guard let repo = stickerRepo,
              let idx = installedStickerPacks.firstIndex(where: { $0.packID == packID }) else { return }
        let target = idx + delta
        guard target >= 0, target < installedStickerPacks.count else { return }
        var ordered = installedStickerPacks
        ordered.swapAt(idx, target)
        do {
            try await repo.reorderPacks(packIDs: ordered.map { $0.packID })
            installedStickerPacks = try await repo.installedPacks().sorted { ($0.sortOrder, $0.packID) < ($1.sortOrder, $1.packID) }
            stickerError = nil
        } catch {
            stickerError = error.asAimError.displayMessage
        }
    }

    func isStickerFavorite(_ assetID: String) -> Bool {
        stickerFavorites.contains { $0.assetID == assetID }
    }

    func toggleStickerFavorite(_ asset: StickerAsset) async {
        guard let repo = stickerRepo, !asset.assetID.isEmpty else { return }
        let favorite = isStickerFavorite(asset.assetID)
        do {
            if favorite {
                try await repo.removeFavorite(assetID: asset.assetID)
                stickerFavorites.removeAll { $0.assetID == asset.assetID }
                env?.toast = "已取消收藏"
            } else {
                try await repo.addFavorite(assetID: asset.assetID, packID: asset.packID, stickerID: asset.stickerID)
                stickerFavorites.insert(asset, at: 0)
                env?.toast = "已收藏表情"
            }
            stickerError = nil
        } catch {
            stickerError = error.asAimError.displayMessage
        }
    }

    func previewSticker(_ asset: StickerAsset?) {
        stickerPreview = asset
    }

    // MARK: - Sticker cache

    func stickerCacheKey(_ asset: StickerAsset, thumbnail: Bool = false) -> String {
        "\(asset.assetID)|\(thumbnail ? "t" : "f")|\(asset.version)"
    }

    func ensureStickerCached(_ asset: StickerAsset, thumbnail: Bool = false, forceRefresh: Bool = false) async {
        guard let repo = stickerRepo, !asset.assetID.isEmpty else { return }
        let useThumb = thumbnail && (asset.animated || !asset.thumbnail.isEmpty)
        let key = stickerCacheKey(asset, thumbnail: useThumb)
        if !forceRefresh {
            if let url = stickerPaths[key], FileManager.default.fileExists(atPath: url.path) { return }
            if stickerLoadsInFlight.contains(key) || stickerFailed.contains(key) { return }
        }
        stickerLoadsInFlight.insert(key)
        if forceRefresh { stickerFailed.remove(key) }
        defer { stickerLoadsInFlight.remove(key) }
        do {
            let url = try await repo.cachedAsset(
                assetID: asset.assetID,
                format: asset.format,
                version: asset.version,
                thumbnail: useThumb,
                sha256: useThumb ? "" : asset.sha256,
                forceRefresh: forceRefresh
            )
            stickerPaths[key] = url
            stickerFailed.remove(key)
        } catch {
            stickerFailed.insert(key)
        }
    }

    func clearStickerCache() async {
        guard let repo = stickerRepo else { return }
        repo.clearCache()
        stickerPaths.removeAll()
        stickerFailed.removeAll()
        env?.toast = "已清理表情缓存"
    }

    // MARK: - Send sticker

    func sendSticker(_ asset: StickerAsset) async {
        guard !asset.assetID.isEmpty else { return }
        guard !stickerSending.contains(asset.assetID) else { return }
        stickerSending.insert(asset.assetID)
        defer { stickerSending.remove(asset.assetID) }
        let payload = StickerPayload(
            packID: asset.packID,
            stickerID: asset.stickerID,
            assetID: asset.assetID,
            format: asset.format,
            thumbnail: asset.thumbnail,
            altText: asset.altText,
            version: asset.version
        )
        let draft = OutgoingDraft.sticker(payload: payload)
        let payloadData = (try? JSONEncoder().encode(payload)) ?? Data()
        let content = String(data: payloadData, encoding: .utf8) ?? "{}"
        let localID = "local-\(UUID().uuidString.lowercased())"
        let optimistic = ChatMessage(
            clientMsgID: localID,
            sendID: me,
            recvID: target.isGroup ? "" : target.peerID,
            groupID: target.groupID,
            sessionType: target.isGroup ? 3 : 1,
            contentType: ContentTypes.custom,
            content: content,
            sendTime: Int64(Date().timeIntervalSince1970 * 1000),
            status: MessageStatus.sending
        )
        messages.append(optimistic)
        let sent = await publish(draft: draft, localID: localID, quoted: nil)
        if sent {
            await recordRecentUsage(asset)
        }
    }

    private func recordRecentUsage(_ asset: StickerAsset) async {
        stickerRecents.removeAll { $0.assetID == asset.assetID }
        stickerRecents.insert(asset, at: 0)
        if stickerRecents.count > 30 { stickerRecents = Array(stickerRecents.prefix(30)) }
        try? await stickerRepo?.reportRecent(assetID: asset.assetID, packID: asset.packID, stickerID: asset.stickerID)
    }

    // MARK: - Convert chat image to personal sticker / favorite

    /// 微信式长按图片操作：把聊天图片上传到 AIM 对象存储并落稳定 custom assetID，再收藏。
    /// `sourceType`: "original_image" 表示收藏原图；"custom_sticker" 表示转换为自定义表情。
    func addChatImageAsSticker(imageURL: String, thumbURL: String, sourceType: String) async {
        guard let repo = stickerRepo else { return }
        let raw = imageURL.isEmpty ? thumbURL : imageURL
        guard !raw.isEmpty else {
            env?.toast = "图片尚未下载，无法收藏"
            return
        }
        do {
            let data: Data
            if raw.hasPrefix("http://") || raw.hasPrefix("https://") {
                guard let url = URL(string: raw) else { throw AimError(kind: .state, message: "图片地址无效") }
                data = try await repo.downloadRemote(url)
            } else {
                let path = raw.replacingOccurrences(of: "file://", with: "")
                data = try Data(contentsOf: URL(fileURLWithPath: path))
            }
            guard !data.isEmpty else { throw AimError(kind: .state, message: "图片内容为空") }
            let lower = raw.lowercased()
            let format: String
            let ext: String
            let mime: String
            if lower.hasSuffix(".gif") {
                format = "gif"; ext = "gif"; mime = "image/gif"
            } else if lower.hasSuffix(".webp") {
                format = "webp"; ext = "webp"; mime = "image/webp"
            } else {
                format = "png"; ext = "png"; mime = "image/png"
            }
            let tmpDir = FileManager.default.temporaryDirectory
            let tmp = tmpDir.appendingPathComponent("sticker_\(UUID().uuidString.lowercased()).\(ext)")
            var uploadData = data
            if format == "png" {
                // 非 PNG 图片统一转码成 PNG，保证各端解码一致；GIF/WebP 保留原格式。
                if let ui = UIImage(data: data), lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg") {
                    uploadData = ui.pngData() ?? data
                }
            }
            try uploadData.write(to: tmp, options: .atomic)
            defer { try? FileManager.default.removeItem(at: tmp) }
            let uploaded = try await backend.uploadFile(path: tmp.path, name: tmp.lastPathComponent, contentType: mime)
            let size = Int64(uploadData.count)
            let dims = UIImage(data: uploadData)?.size ?? .zero
            let asset = try await repo.createCustomAsset(
                uploadedURL: uploaded.url,
                format: format,
                altText: sourceType == "original_image" ? "聊天图片" : "自定义表情",
                width: Int(dims.width), height: Int(dims.height), size: size,
                sourceType: sourceType
            )
            guard let asset else { throw AimError(kind: .decode, message: "服务端未返回表情资源") }
            try await repo.addFavorite(assetID: asset.assetID, packID: asset.packID, stickerID: asset.stickerID)
            stickerFavorites.removeAll { $0.assetID == asset.assetID }
            stickerFavorites.insert(asset, at: 0)
            env?.toast = sourceType == "original_image" ? "已收藏原图到「我的收藏」" : "已转换为自定义表情并收藏"
            stickerError = nil
            // 立即预热本地缓存，保证刚收藏的表情可以直接发送与显示。
            await ensureStickerCached(asset, thumbnail: false, forceRefresh: true)
        } catch {
            stickerError = error.asAimError.displayMessage
            env?.toast = "收藏表情失败：\(error.asAimError.displayMessage)"
        }
    }

    @discardableResult
    private func publish(draft: OutgoingDraft, localID: String, quoted: ChatMessage?) async -> Bool {
        do {
            var payload = draft
            if let quoted {
                if draft.type == .atText {
                    payload = OutgoingDraft.atText(text: draft.text ?? "", mentions: draft.mentions ?? [],
                                                    quotedMessage: Self.quotePayload(quoted))
                } else {
                    payload = OutgoingDraft.quote(text: draft.text ?? "", quotedMessage: Self.quotePayload(quoted))
                    messages.removeAll { $0.clientMsgID == localID }
                }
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
            return true
        } catch {
            if let idx = messages.firstIndex(where: { $0.clientMsgID == localID }) {
                messages[idx].status = MessageStatus.failed
            }
            errorMessage = error.asAimError.displayMessage
            return false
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
        } else if case .atText(let text, let mentions, _, _) = message.body, !mentions.isEmpty {
            await appendOptimisticAtText(text: text, mentions: mentions, quoting: nil)
        } else if case .location(let body) = message.body, body.hasValidCoordinate {
            await resendLocation(body)
        } else if case .sticker(let body) = message.body, body.hasStableAsset {
            // 表情和普通消息一样可重发：按稳定 assetID 重建 payload，失败态由 sendSticker 重新拉起。
            let asset = StickerAsset(
                assetID: body.assetID, packID: body.packID, stickerID: body.stickerID,
                altText: body.altText, format: body.format, version: body.version,
                thumbnail: body.thumbnail
            )
            await sendSticker(asset)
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
            let text: String
            if case .text(let value) = message.body {
                text = value
            } else if case .atText(let value, _, _, _) = message.body {
                text = value
            } else {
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
        guard !markReadInFlight else {
            markReadPending = true
            return
        }
        let conversationID = target.conversationID
        let uid = me
        markReadInFlight = true
        repeat {
            markReadPending = false
            try? await backend.markConversationRead(conversationID: conversationID)
            guard me == uid else { break }
            await env?.refreshBadges()
        } while markReadPending && me == uid
        markReadInFlight = false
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
