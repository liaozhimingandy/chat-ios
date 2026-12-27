import Foundation

/// 会话 ID 规则（AIM ID Standard 1.1）：与 AIM Server `pkg/common/convid`、
/// SDK Core `pkg/utils/convid.go`、Android `ConversationIds` 完全一致，不在本地自造第二套规则。
///
/// - 单聊：`si_<较小的userID>$<较大的userID>`
/// - 单聊通知：`sn_<a>$<b>`；通知：`n_<a>$<b>`（群通知 `n_<groupID>`）
/// - 群聊：`sg_<groupID>`（groupID 自带 `g_` 前缀）
///
/// 1.0 用 `_` 拼接，userID 自带的 `u_` 会和分隔符撞车（`si_u_A_u_B` 无法切开），因此改成 `$`。
/// 分隔符不能用 `.`：SDK Core 本地库按 `im_message_<conversationID>` 建表，GORM 会把 `.` 当 schema 分隔符。
enum ConversationIDs {
    static let separator = "$"

    static func direct(_ a: String, _ b: String) -> String {
        let pair = [a, b].sorted()
        return "si_\(pair[0])\(separator)\(pair[1])"
    }

    static func group(_ groupID: String) -> String { "sg_\(groupID)" }

    static func isGroup(_ conversationID: String) -> Bool {
        conversationID.hasPrefix("sg_") || conversationID.hasPrefix("g_")
    }

    static func isDirect(_ conversationID: String) -> Bool {
        conversationID.hasPrefix("si_")
    }

    /// 从单聊会话 ID 里解析对端 userID；非 1.1 格式返回空，调用方应改用会话记录里的 user_id。
    static func peer(of conversationID: String, me: String) -> String {
        guard conversationID.hasPrefix("si_") else { return "" }
        let rest = String(conversationID.dropFirst(3))
        let parts = rest.components(separatedBy: separator)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return "" }
        if parts[0] == me { return parts[1] }
        if parts[1] == me { return parts[0] }
        return ""
    }

    static func groupID(of conversationID: String) -> String {
        if conversationID.hasPrefix("sg_") { return String(conversationID.dropFirst(3)) }
        if conversationID.hasPrefix("g_") { return String(conversationID.dropFirst(2)) }
        return ""
    }
}