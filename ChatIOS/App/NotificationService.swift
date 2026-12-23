import Foundation
import UserNotifications

/// 本地通知与角标。
///
/// 说明：普通消息的离线推送依赖 APNs + 服务端推送通道；当前 AIM Server 侧只提供
/// 在线 WebSocket 与 VoIP 推送接口，因此这里只负责「App 在后台但进程仍存活」时的
/// 本地通知，不伪造远程推送能力。
@MainActor
final class NotificationService {
    private let settings: AppSettings
    private let center = UNUserNotificationCenter.current()
    private var authorized = false

    init(settings: AppSettings) {
        self.settings = settings
    }

    func bootstrap() async {
        center.delegate = NotificationDelegate.shared
        do {
            authorized = try await center.requestAuthorization(options: [.alert, .badge, .sound])
        } catch {
            authorized = false
        }
    }

    var isAuthorized: Bool { authorized }

    func updateBadge(_ count: Int) {
        center.setBadgeCount(max(0, count))
    }

    func notify(messages: [ChatMessage], activeUserID: String) {
        guard settings.notificationsEnabled, authorized else { return }
        for message in messages where message.sendID != activeUserID && !message.isNotice {
            let content = UNMutableNotificationContent()
            let sender = message.senderNickname.isEmpty ? message.sendID : message.senderNickname
            let mentioned = message.body.mentions(userID: activeUserID)
            content.title = mentioned ? "\(sender)（有人@你）" : sender
            if settings.notificationPreview {
                content.body = mentioned ? "@你：\(message.preview)" : message.preview
            } else {
                content.body = mentioned ? "有人在群里 @ 了你" : "你收到一条新消息"
            }
            if settings.notificationSound { content.sound = .default }
            content.userInfo = [
                "conversation_id": ConversationIDResolver.resolve(message: message, me: activeUserID),
                "peer_id": message.sendID,
                "group_id": message.groupID,
            ]
            let request = UNNotificationRequest(identifier: message.clientMsgID.isEmpty ? UUID().uuidString : message.clientMsgID,
                                                content: content,
                                                trigger: nil)
            center.add(request)
        }
    }

    /// 本地立即弹出的“应用内提示”（例如被踢下线、登录过期）。
    func notifySystem(title: String, body: String) {
        guard settings.notificationsEnabled, authorized else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}

/// 会话 ID 推导：事件、消息里可能只带 recvID/groupID，需要还原成会话 ID。
enum ConversationIDResolver {
    static func resolve(message: ChatMessage, me: String) -> String {
        if !message.groupID.isEmpty { return ConversationIDs.group(message.groupID) }
        let peer = message.sendID == me ? message.recvID : message.sendID
        guard !peer.isEmpty, !me.isEmpty else { return "" }
        return ConversationIDs.direct(me, peer)
    }
}

final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationDelegate()

    /// 前台也展示横幅，符合 IM 使用预期。
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .badge])
    }
}
