import Foundation

/// 会话 ID 规则：与 AIM Server / Android 客户端保持一致，不在本地自造第二套规则。
///
/// - 单聊：`si_<较小的userID>_<较大的userID>`
/// - 群聊：`sg_<groupID>`
enum ConversationIDs {
    static func direct(_ a: String, _ b: String) -> String {
        let pair = [a, b].sorted()
        return "si_\(pair[0])_\(pair[1])"
    }

    static func group(_ groupID: String) -> String { "sg_\(groupID)" }

    static func isGroup(_ conversationID: String) -> Bool {
        conversationID.hasPrefix("sg_")
    }

    static func isDirect(_ conversationID: String) -> Bool {
        conversationID.hasPrefix("si_")
    }

    /// 从单聊会话 ID 里解析对端 userID。
    ///
    /// userID 里可能带下划线（例如 `demo_probe_d`），因此必须先按“已知自己的 ID”整词匹配，
    /// 再退化为按第一个下划线切分。
    static func peer(of conversationID: String, me: String) -> String {
        guard conversationID.hasPrefix("si_") else { return "" }
        let rest = String(conversationID.dropFirst(3))
        if !me.isEmpty {
            if rest.hasPrefix(me + "_") { return String(rest.dropFirst(me.count + 1)) }
            if rest.hasSuffix("_" + me) { return String(rest.dropLast(me.count + 1)) }
        }
        guard let idx = rest.firstIndex(of: "_") else { return "" }
        let first = String(rest[rest.startIndex..<idx])
        let second = String(rest[rest.index(after: idx)...])
        if first == me { return second }
        if second == me { return first }
        return second
    }

    static func groupID(of conversationID: String) -> String {
        isGroup(conversationID) ? String(conversationID.dropFirst(3)) : ""
    }
}
