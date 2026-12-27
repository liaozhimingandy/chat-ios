import Combine
import Foundation
import UIKit

/// SDK 事件的轻量分发中心。
///
/// 页面只订阅“发生了什么”，不各自去解析 SDK 的原始 JSON。
@MainActor
final class IMEventHub: ObservableObject {
    /// 收到的新消息（已解析成 ChatMessage）。
    @Published private(set) var incomingMessages: [ChatMessage] = []
    /// 会话列表需要刷新。
    @Published private(set) var conversationRevision = 0
    /// 好友/好友申请需要刷新。
    @Published private(set) var friendshipRevision = 0
    /// 群资料/群成员需要刷新。
    @Published private(set) var groupRevision = 0
    /// 发送状态更新（clientMsgID → 最新消息）。
    @Published private(set) var sendUpdates: [String: ChatMessage] = [:]
    /// 登录态类事件（sdk.login / 被踢下线等）。
    @Published private(set) var sessionRevision = 0

    func publish(messages: [ChatMessage]) {
        guard !messages.isEmpty else { return }
        incomingMessages = messages
        conversationRevision &+= 1
    }

    func publishSendUpdate(_ message: ChatMessage) {
        sendUpdates[message.clientMsgID] = message
        conversationRevision &+= 1
    }

    func publishConversationChange() { conversationRevision &+= 1 }
    func publishFriendshipChange() { friendshipRevision &+= 1 }
    func publishGroupChange() { groupRevision &+= 1 }
    func publishSessionChange() { sessionRevision &+= 1 }
}

/// 组合根：把配置、认证、SDK、通话、通知串起来。
@MainActor
final class AppEnvironment: ObservableObject {
    let settings: AppSettings
    let auth: AuthRepository
    let events = IMEventHub()
    let callHistory: CallHistoryStore
    let callManager: CallManager
    let notifications: NotificationService
    let stickers: StickerRepository

    @Published var toast: String?
    @Published var unreadMessages: Int = 0
    @Published var pendingFriendRequests: Int = 0
    @Published var activeUserID: String = ""

    private var eventTask: Task<Void, Never>?
    private var badgeTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()

    init() {
        let settings = AppSettings()
        let history = CallHistoryStore()
        let auth = AuthRepository(settings: settings)
        self.settings = settings
        self.callHistory = history
        self.auth = auth
        self.stickers = StickerRepository(settings: settings, auth: auth)
        self.notifications = NotificationService(settings: settings)
        self.callManager = CallManager(backend: auth.backend, auth: auth, settings: settings, history: history)

        auth.$phase
            .receive(on: RunLoop.main)
            .sink { [weak self] phase in
                guard let self else { return }
                if phase == .signedIn { self.didSignIn() } else if phase == .signedOut { self.didSignOut() }
            }
            .store(in: &cancellables)

        auth.$session
            .receive(on: RunLoop.main)
            .sink { [weak self] session in
                guard let self else { return }
                self.activeUserID = session?.userID ?? ""
                if let session { self.callHistory.bind(localAccountID: session.localAccountID) }
            }
            .store(in: &cancellables)
    }

    func start() async {
        await notifications.bootstrap()
        await auth.bootstrap()
        startEventPump()
        scheduleBadgeRefresh()
    }

    private func didSignIn() {
        startEventPump()
        scheduleBadgeRefresh()
        Task { await callManager.checkActiveCallOnLaunch() }
    }

    private func didSignOut() {
        eventTask?.cancel()
        eventTask = nil
        badgeTask?.cancel()
        badgeTask = nil
        unreadMessages = 0
        pendingFriendRequests = 0
        callManager.reset()
    }

    // MARK: - 事件泵

    private func startEventPump() {
        guard auth.phase == .signedIn else { return }
        eventTask?.cancel()
        let backend = auth.backend
        let hub = events
        eventTask = Task { [weak self] in
            for await event in backend.events() {
                if Task.isCancelled { return }
                self?.handle(event, hub: hub)
            }
        }
    }

    private func handle(_ event: AimEvent, hub: IMEventHub) {
        let payload = event.payload
        let type = event.type

        switch true {
        case type == "sdk.login":
            hub.publishSessionChange()
            scheduleBadgeRefresh()
            Task { await auth.refreshProfile() }

        case type.hasPrefix("im.message.send_"):
            if let message = Self.message(from: payload) {
                hub.publishSendUpdate(message)
            }

        case type == "im.business.message_received",
             type == "im.message.offline",
             type == "im.offline_message",
             type == "im.online_only_message":
            let messages = Self.messages(from: payload)
            if !messages.isEmpty {
                hub.publish(messages: messages)
                scheduleBadgeRefresh()
                if UIApplication.shared.applicationState != .active {
                    notifications.notify(messages: messages, activeUserID: activeUserID)
                }
            }

        case type.hasPrefix("im.conversation."):
            hub.publishConversationChange()

        case type.hasPrefix("im.friend."):
            hub.publishFriendshipChange()
            scheduleBadgeRefresh()

        case type.hasPrefix("im.group."):
            hub.publishGroupChange()
            hub.publishConversationChange()

        case type.hasPrefix("rtc."):
            callManager.handle(event)

        default:
            if type.contains("logout") || type.contains("kicked") {
                toast = "账号已在其他设备退出登录"
                Task { await auth.logout() }
            }
        }
    }

    // MARK: - 角标

    private func scheduleBadgeRefresh() {
        badgeTask?.cancel()
        badgeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            await self?.refreshBadges()
        }
    }

    func refreshBadges() async {
        guard auth.phase == .signedIn else {
            unreadMessages = 0
            pendingFriendRequests = 0
            return
        }
        if let conversations = try? await auth.backend.conversations() {
            unreadMessages = conversations.reduce(0) { $0 + max(0, $1.unreadCount) }
        }
        if let applications = try? await auth.backend.friendApplications() {
            pendingFriendRequests = applications.filter { $0.isPending }.count
        }
        notifications.updateBadge(unreadMessages + pendingFriendRequests)
    }

    // MARK: - 事件解析

    static func messages(from payload: [String: Any]) -> [ChatMessage] {
        for key in ["messageList", "messages", "msgList"] {
            if let list = payload[key] as? [[String: Any]] {
                return list.compactMap { ChatMessage(json: $0) }
            }
        }
        if let message = message(from: payload) { return [message] }
        if let data = payload["data"] as? [String: Any] {
            return messages(from: data)
        }
        return []
    }

    static func message(from payload: [String: Any]) -> ChatMessage? {
        for key in ["message", "msg", "data", "messageInfo"] {
            guard let dict = payload[key] as? [String: Any] else { continue }
            if let message = ChatMessage(json: dict) { return message }
            if let nested = message(from: dict) { return nested }
        }
        if payload["clientMsgID"] != nil || payload["contentType"] != nil {
            return ChatMessage(json: payload)
        }
        return nil
    }
}
