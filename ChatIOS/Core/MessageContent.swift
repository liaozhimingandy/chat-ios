import Foundation

/// 已解码的消息正文。渲染层只依赖这个枚举，不再直接解析 JSON。
enum MessageBody: Equatable {
    case text(String)
    case atText(text: String, mentions: [MentionElem], quotedSender: String, quotedText: String)
    case image(url: String, thumbURL: String, width: Int, height: Int, name: String)
    case video(url: String, thumbURL: String, duration: Int, name: String)
    case voice(url: String, duration: Int)
    case file(url: String, name: String, size: Int64, mime: String)
    case location(LocationBody)
    case quote(text: String, quotedSender: String, quotedText: String)
    case merge(title: String, summary: [String], count: Int)
    case card(userID: String, nickname: String, faceURL: String)
    case sticker(StickerBody)
    case callRecord(callID: String, video: Bool, status: String, outgoing: Bool, durationSeconds: Int64, endReason: String)
    case notice(label: String, detail: String)
    case unsupported(type: Int, text: String)

    var shortText: String {
        switch self {
        case .text(let t): return t.replacingOccurrences(of: "\n", with: " ")
        case .atText(let t, _, _, _): return t.replacingOccurrences(of: "\n", with: " ")
        case .image: return "[图片]"
        case .video: return "[视频]"
        case .voice: return "[语音]"
        case .file(_, let name, _, _): return "[文件] \(name)"
        case .location(let body): return "[位置] \(body.title)"
        case .quote(let text, _, _):
            let t = text.replacingOccurrences(of: "\n", with: " ")
            return t.isEmpty ? "[引用消息]" : t
        case .merge(_, _, _): return "[聊天记录]"
        case .card(_, let nickname, _): return "[名片] \(nickname)"
        case .sticker: return "[表情]"
        case .callRecord(_, let video, _, _, _, _): return video ? "视频通话" : "语音通话"
        case .notice(let label, _): return label
        case .unsupported(_, let text): return text.isEmpty ? "[消息]" : text
        }
    }

    var isImage: Bool { if case .image = self { return true }; return false }
    var isVoice: Bool { if case .voice = self { return true }; return false }
    var isVideo: Bool { if case .video = self { return true }; return false }
    var isFile: Bool { if case .file = self { return true }; return false }
    var isText: Bool {
        if case .text = self { return true }
        if case .atText = self { return true }
        return false
    }
    var isAtText: Bool { if case .atText = self { return true }; return false }

    /// 当前消息是否命中指定用户的 @ 提醒（@所有人或明确 @ 该用户）。
    func mentions(userID: String) -> Bool {
        guard case .atText(_, let mentions, _, _) = self else { return false }
        let me = userID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !me.isEmpty else { return false }
        return mentions.contains { $0.isAll || $0.userID == me }
    }

    var containsAtAll: Bool {
        guard case .atText(_, let mentions, _, _) = self else { return false }
        return mentions.contains { $0.isAll }
    }
}

/// AIM 消息正文解码。
///
/// 移植自 Android `MessageContent`：服务端/旧 SDK 返回的 content 可能是
/// 纯文本、JSON（pictureElem / soundElem / ...）、被 Base64 包过一层的 JSON，
/// 或者是外层 `{"content": "..."}`。这里统一收敛成 `MessageBody`。
enum MessageContent {
    static let notices: [Int: String] = [
        1201: "好友已通过",
        1202: "好友申请被拒",
        1203: "好友申请",
        1501: "群聊已创建",
        1502: "群资料变更",
        1503: "入群申请",
        1504: "成员退出群聊",
        1505: "入群申请已通过",
        1506: "入群申请被拒绝",
        1507: "群主已转让",
        1508: "成员被移出群聊",
        1509: "成员被邀请入群",
        1510: "新成员加入群聊",
        1511: "群聊已解散",
        1512: "成员被禁言",
        1513: "成员已解除禁言",
        1514: "全员禁言已开启",
        1515: "全员禁言已关闭",
        1516: "群成员资料变更",
        1517: "成员被设为管理员",
        1518: "成员被取消管理员",
        1519: "群公告已更新",
        1520: "群名称已更新",
        2101: "消息已撤回",
        2102: "消息已删除",
    ]

    private static let base64Pattern = try? NSRegularExpression(pattern: "^[A-Za-z0-9+/=\\r\\n]+$")

    // MARK: - 文本归一化

    static func decodeUTF8(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "" }
        let direct = normalizeTextPayload(trimmed)
        if direct != trimmed { return direct }
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") { return raw }
        if trimmed.count >= 2, trimmed.hasPrefix("\""), trimmed.hasSuffix("\"") {
            if let data = "{\"v\":\(trimmed)}".data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let inner = obj["v"] as? String, !inner.isEmpty {
                return decodeUTF8(inner)
            }
        }
        if trimmed.count >= 8, trimmed.count % 4 == 0, isBase64Shaped(trimmed),
           let data = Data(base64Encoded: trimmed, options: [.ignoreUnknownCharacters]),
           let decoded = String(data: data, encoding: .utf8), !decoded.isEmpty,
           decoded.unicodeScalars.allSatisfy({ $0.value >= 32 || $0 == "\n" || $0 == "\r" || $0 == "\t" }) {
            return normalizeTextPayload(decoded)
        }
        return raw
    }

    private static func isBase64Shaped(_ s: String) -> Bool {
        guard let regex = base64Pattern else { return false }
        let range = NSRange(s.startIndex..<s.endIndex, in: s)
        return regex.firstMatch(in: s, options: [], range: range) != nil
    }

    private static func normalizeTextPayload(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"), trimmed.hasSuffix("}") else { return text }
        guard let obj = parseObject(trimmed), obj.count == 1, let content = obj["content"] as? String else {
            return text
        }
        return content
    }

    // MARK: - 主解码入口

    static func decode(_ msg: ChatMessage) -> MessageBody {
        let raw = decodeUTF8(msg.content).trimmingCharacters(in: .whitespacesAndNewlines)
        let type = msg.contentType

        if let label = notices[type] {
            return .notice(label: label, detail: noticeDetail(raw))
        }

        switch type {
        case ContentTypes.text, ContentTypes.advancedText, ContentTypes.markdown:
            if let obj = parseObject(raw) {
                if let c = obj["content"] as? String { return .text(c) }
                if type != ContentTypes.text, let t = obj["text"] as? String { return .text(t) }
            }
            return .text(raw)

        case ContentTypes.atText:
            let obj = parseObject(raw)
            let text = (obj?["text"] as? String) ?? normalizeTextPayload(raw)
            let mentions = decodeMentions(text: text, obj: obj)
            let quoted = (obj?["quoteMessage"] as? [String: Any]) ?? (obj?["message"] as? [String: Any])
            var quotedSender = ""
            var quotedText = ""
            if let quoted {
                quotedSender = (quoted["senderNickname"] as? String) ?? ""
                let ct = (quoted["contentType"] as? Int) ?? ContentTypes.text
                let content = (quoted["content"] as? String) ?? ""
                quotedText = ChatMessage(clientMsgID: "", contentType: ct, content: content).body.shortText
            }
            return .atText(text: text, mentions: mentions, quotedSender: quotedSender, quotedText: quotedText)

        case ContentTypes.picture:
            let obj = unwrapMediaElem(parseObject(raw))
            let source = obj?["sourcePicture"] as? [String: Any]
            let big = obj?["bigPicture"] as? [String: Any]
            let snapshot = obj?["snapshotPicture"] as? [String: Any]
            let url = choose(source?["url"] as? String,
                             big?["url"] as? String,
                             obj?["url"] as? String,
                             isURLish(raw) ? raw : nil)
            // 缩略图优先缩略资源：snapshotUrl / snapshotPicture.url，其次 bigPicture，
            // 最后才退回原图（sourcePicture）。原顺序把 source 放第一位，导致 thumb == url，
            // 列表里永远拉原图。
            let thumb = choose(obj?["snapshotUrl"] as? String,
                               snapshot?["url"] as? String,
                               big?["url"] as? String,
                               url)
            let width = (source?["width"] as? Int) ?? (obj?["width"] as? Int) ?? 0
            let height = (source?["height"] as? Int) ?? (obj?["height"] as? Int) ?? 0
            return .image(url: url, thumbURL: thumb, width: width, height: height,
                          name: (obj?["fileName"] as? String) ?? "图片")

        case ContentTypes.video:
            let obj = unwrapMediaElem(parseObject(raw))
            return .video(
                url: choose(obj?["videoUrl"] as? String, obj?["url"] as? String, isURLish(raw) ? raw : nil),
                thumbURL: choose(obj?["snapshotUrl"] as? String, obj?["thumbUrl"] as? String),
                duration: (obj?["duration"] as? Int) ?? 0,
                name: (obj?["fileName"] as? String) ?? "视频"
            )

        case ContentTypes.voice:
            let obj = unwrapMediaElem(parseObject(raw))
            return .voice(
                url: choose(obj?["sourceUrl"] as? String, obj?["url"] as? String, isURLish(raw) ? raw : nil),
                duration: (obj?["duration"] as? Int) ?? 0
            )

        case ContentTypes.file:
            let obj = unwrapMediaElem(parseObject(raw))
            let size = int64(obj?["fileSize"]) ?? int64(obj?["size"]) ?? 0
            return .file(
                url: choose(obj?["fileUrl"] as? String, obj?["url"] as? String, obj?["sourceUrl"] as? String,
                            raw.hasPrefix("http") ? raw : nil),
                name: (obj?["fileName"] as? String) ?? "文件",
                size: size,
                mime: (obj?["fileType"] as? String) ?? "application/octet-stream"
            )

        case ContentTypes.location:
            // 基础三字段保持历史语义，地点名/地址/坐标系/精度为可选扩展字段。
            // 兼容 SDK 直接存平铺 locationElem 与 `{"locationElem":{...}}` 两种历史形态。
            let obj = parseObject(raw)
            let elem = (obj?["locationElem"] as? [String: Any]) ?? obj
            return .location(LocationBody.decode(elem))

        case ContentTypes.quote:
            let obj = parseObject(raw)
            let quoted = (obj?["quoteMessage"] as? [String: Any]) ?? (obj?["message"] as? [String: Any])
            let quotedText: String = {
                guard let quoted else { return "" }
                let ct = (quoted["contentType"] as? Int) ?? ContentTypes.text
                let content = (quoted["content"] as? String) ?? ""
                let tmp = ChatMessage(clientMsgID: "", contentType: ct, content: content)
                return tmp.body.shortText
            }()
            return .quote(
                text: (obj?["text"] as? String) ?? raw,
                quotedSender: (quoted?["senderNickname"] as? String) ?? "",
                quotedText: quotedText
            )

        case ContentTypes.merger:
            let obj = parseObject(raw)
            let summary = (obj?["summaryList"] as? [String])?.filter { !$0.isEmpty } ?? []
            let count = (obj?["messageList"] as? [Any])?.count ?? (obj?["count"] as? Int) ?? summary.count
            return .merge(title: (obj?["title"] as? String) ?? "聊天记录", summary: summary, count: count)

        case ContentTypes.card:
            let obj = parseObject(raw)
            return .card(
                userID: (obj?["userID"] as? String) ?? "",
                nickname: (obj?["nickname"] as? String) ?? "",
                faceURL: (obj?["faceURL"] as? String) ?? ""
            )

        case ContentTypes.custom:
            let obj = parseObject(raw)
            if let sticker = parseSticker(obj, raw: raw) {
                return .sticker(sticker)
            }
            return .unsupported(type: type, text: (obj?["description"] as? String) ?? raw)

        case ContentTypes.voiceCall, ContentTypes.videoCall:
            let obj = parseObject(raw)
            return .callRecord(
                callID: (obj?["callID"] as? String) ?? "",
                video: type == ContentTypes.videoCall || (obj?["callType"] as? String) == "video",
                status: (obj?["status"] as? String) ?? "completed",
                outgoing: (obj?["outgoing"] as? Bool) ?? false,
                durationSeconds: int64(obj?["duration"]) ?? 0,
                endReason: (obj?["endReason"] as? String) ?? ""
            )

        default:
            return .unsupported(type: type, text: raw.isEmpty ? "[暂不支持的消息类型 \(type)]" : raw)
        }
    }

    // MARK: - Sticker 解析

    /// 兼容三类 Custom(110) 负载：
    /// 1. 新协议 SDK CustomElem envelope：`{data:"<json>", extension:"sticker", description:"[表情]"}`；
    /// 2. 旧协议顶层：`{customType:"sticker", url:"..."}`；
    /// 3. 嵌套 `sticker` / `data` 对象。
    /// 兼容 version 的三种 JSON 形态（数字 / NSNumber / 字符串），缺省为 1。
    private static func stickerVersion(_ value: Any?) -> Int {
        if let v = value as? Int { return v }
        if let v = value as? NSNumber { return v.intValue }
        if let s = value as? String, let v = Int(s) { return v }
        return 1
    }

    private static func parseSticker(_ obj: [String: Any]?, raw: String) -> StickerBody? {
        var candidates: [[String: Any]] = []
        if let obj {
            if (obj["customType"] as? String) == "sticker" { candidates.append(obj) }
            if let dataObj = obj["data"] as? [String: Any] { candidates.append(dataObj) }
            if let dataStr = obj["data"] as? String, let inner = parseObject(dataStr) { candidates.append(inner) }
            if let nested = obj["sticker"] as? [String: Any] { candidates.append(nested) }
        }
        if candidates.isEmpty, let root = parseObject(raw),
           (root["customType"] as? String) == "sticker" || root["assetID"] != nil {
            candidates.append(root)
        }
        for candidate in candidates {
            let type = (candidate["customType"] as? String) ?? ""
            let assetID = (candidate["assetID"] as? String) ?? ""
            let url = (candidate["url"] as? String) ?? ""
            if assetID.isEmpty {
                // Legacy minimal sticker: only url is present and top-level type is sticker.
                guard type == "sticker", !url.isEmpty, candidate["packID"] == nil else { continue }
                let alt = (candidate["altText"] as? String) ?? ""
                return StickerBody(altText: alt.isEmpty ? "表情" : alt, url: url)
            }
            if !type.isEmpty && type != "sticker" { continue }
            let format = (candidate["format"] as? String) ?? "png"
            let alt = (candidate["altText"] as? String) ?? ""
            let version = Self.stickerVersion(candidate["version"])
            return StickerBody(
                packID: (candidate["packID"] as? String) ?? "",
                stickerID: (candidate["stickerID"] as? String) ?? "",
                assetID: assetID,
                format: format.isEmpty ? "png" : format,
                thumbnail: (candidate["thumbnail"] as? String) ?? "",
                altText: alt.isEmpty ? "表情" : alt,
                version: max(0, version),
                url: url
            )
        }
        return nil
    }

    // MARK: - 撤回文案

    /// 撤回提示只展示可读文案，禁止把 SDK 通知正文里的 JSON 直接暴露给用户。
    static func revokedNoticeText(_ message: ChatMessage, me: String, isGroup: Bool) -> String {
        let detail: String
        if case .notice(_, let d) = decode(message) { detail = d } else { detail = "" }
        let obj = parseObject(detail)
        let revokerID = choose(obj?["revokerID"] as? String,
                               obj?["revokerId"] as? String,
                               obj?["operatorID"] as? String).isEmpty
            ? message.sendID
            : choose(obj?["revokerID"] as? String, obj?["revokerId"] as? String, obj?["operatorID"] as? String)
        let revokerNickname = choose(obj?["revokerNickname"] as? String, obj?["operatorNickname"] as? String)
        let actor: String
        if !revokerID.isEmpty && revokerID == me {
            actor = "你"
        } else if !isGroup {
            actor = "对方"
        } else if !revokerNickname.isEmpty {
            actor = revokerNickname
        } else if message.sendID == revokerID && !message.senderNickname.isEmpty {
            actor = message.senderNickname
        } else {
            actor = "群成员"
        }
        return "\(actor)撤回了一条消息"
    }

    // MARK: - @ 提及解析

    /// 优先解析结构化 `mentions`；旧消息无该字段时，按 `atUserList/atUsersInfo`
    /// 在正文中的实际位置推导展示区间（仅用于兼容展示，不反向作为发送结构）。
    static func decodeMentions(text: String, obj: [String: Any]?) -> [MentionElem] {
        if let list = obj?["mentions"] as? [[String: Any]], !list.isEmpty {
            return list.enumerated().compactMap { idx, item in
                MentionElem(json: item, fallbackOrder: idx)
            }.sorted { $0.start < $1.start }
        }
        guard let obj else { return [] }
        let atUserList = (obj["atUserList"] as? [String]) ?? []
        let atUsersInfo = (obj["atUsersInfo"] as? [[String: Any]]) ?? []
        var names: [String: String] = [:]
        for info in atUsersInfo {
            let id = (info["atUserID"] as? String) ?? (info["userID"] as? String) ?? ""
            if id.isEmpty { continue }
            let nick = (info["groupNickname"] as? String) ?? (info["nickname"] as? String) ?? ""
            names[id] = nick.isEmpty ? (id == MentionTypes.allTag ? MentionTypes.allName : id) : nick
        }
        var targets: [(String, String)] = []
        var seen = Set<String>()
        for id in atUserList {
            let normalized = id == MentionTypes.allTag ? MentionTypes.allTag : id
            if normalized.isEmpty || !seen.insert(normalized).inserted { continue }
            let display = names[normalized] ?? (normalized == MentionTypes.allTag ? MentionTypes.allName : normalized)
            targets.append((normalized, display))
        }
        if targets.isEmpty {
            for (id, display) in names where seen.insert(id).inserted {
                targets.append((id, display))
            }
        }
        let ns = text as NSString
        var result: [MentionElem] = []
        var occupied: [NSRange] = []
        for (index, target) in targets.prefix(MentionTypes.maxCount).enumerated() {
            let needle = "@\(target.1)"
            var search = NSRange(location: 0, length: ns.length)
            while search.location < ns.length {
                let found = ns.range(of: needle, options: [], range: search)
                if found.location == NSNotFound { break }
                let overlaps = occupied.contains { NSIntersectionRange($0, found).length > 0 }
                if !overlaps {
                    occupied.append(found)
                    let isAll = target.0 == MentionTypes.allTag
                    result.append(MentionElem(type: isAll ? MentionTypes.all : MentionTypes.user,
                                              userID: isAll ? MentionTypes.allTag : target.0,
                                              displayName: isAll ? MentionTypes.allName : target.1,
                                              start: found.location,
                                              length: found.length,
                                              order: index))
                    break
                }
                let next = found.location + max(found.length, 1)
                search = NSRange(location: next, length: ns.length - next)
            }
        }
        return result.sorted { $0.start < $1.start }.enumerated().map { idx, item in
            var copy = item
            copy.order = idx
            return copy
        }
    }

    // MARK: - 报文解析辅助

    static func parseObject(_ raw: String) -> [String: Any]? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func unwrapMediaElem(_ obj: [String: Any]?) -> [String: Any]? {
        guard let obj else { return nil }
        let keys = ["pictureElem", "videoElem", "soundElem", "fileElem"]
        guard let key = keys.first(where: { obj[$0] != nil }) else { return obj }
        return (obj[key] as? [String: Any]) ?? obj
    }

    private static func noticeDetail(_ raw: String) -> String {
        guard let obj = parseObject(raw) else { return "" }
        for key in ["detail", "text", "content", "notification"] {
            if let v = obj[key] as? String, !v.isEmpty { return v }
        }
        return ""
    }

    private static func isURLish(_ s: String) -> Bool {
        s.hasPrefix("http") || s.hasPrefix("/")
    }

    private static func choose(_ values: String?...) -> String {
        for v in values {
            if let v {
                let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty && t.lowercased() != "null" { return t }
            }
        }
        return ""
    }

    private static func int64(_ any: Any?) -> Int64? {
        if let n = any as? Int64 { return n }
        if let n = any as? Int { return Int64(n) }
        if let n = any as? Double { return Int64(n) }
        if let n = any as? NSNumber { return n.int64Value }
        if let s = any as? String { return Int64(s) }
        return nil
    }

    private static func double(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) }
        return nil
    }
}

// MARK: - 从 SDK 原始 JSON 构造消息

extension ChatMessage {
    /// 解析 SDK 返回的 MsgStruct JSON。
    ///
    /// 与 Android 一致：content 为空时回退到 `textElem/content`、`pictureElem/sourcePath` 等
    /// 分类型元素；时间戳可能是秒（需要 ×1000）。
    init?(json: [String: Any]) {
        let raw: [String: Any] = (json["contentType"] == nil && (json["clientMsgID"] as? String ?? "").isEmpty)
            ? (json["message"] as? [String: Any] ?? json)
            : json
        let contentType = (raw["contentType"] as? Int) ?? 0
        guard contentType != 0 || raw["clientMsgID"] != nil || raw["serverMsgID"] != nil else { return nil }

        var content = (raw["content"] as? String) ?? ""
        if content.isEmpty { content = ChatMessage.contentFromElem(raw, contentType: contentType) }

        var sendTime = (raw["sendTime"] as? Int64) ?? 0
        if sendTime == 0 { sendTime = (raw["createTime"] as? Int64) ?? 0 }
        if sendTime == 0, let n = raw["sendTime"] as? NSNumber { sendTime = n.int64Value }
        if sendTime == 0, let n = raw["createTime"] as? NSNumber { sendTime = n.int64Value }
        if sendTime > 0 && sendTime < 9_999_999_999 { sendTime *= 1000 }

        self.init(
            clientMsgID: (raw["clientMsgID"] as? String) ?? "",
            serverMsgID: (raw["serverMsgID"] as? String) ?? "",
            sendID: (raw["sendID"] as? String) ?? "",
            recvID: (raw["recvID"] as? String) ?? "",
            groupID: (raw["groupID"] as? String) ?? "",
            sessionType: (raw["sessionType"] as? Int) ?? ((raw["groupID"] as? String)?.isEmpty == false ? 3 : 1),
            contentType: contentType,
            content: content,
            sendTime: sendTime,
            status: (raw["status"] as? Int) ?? MessageStatus.sent,
            senderNickname: (raw["senderNickname"] as? String) ?? "",
            senderFaceURL: (raw["senderFaceUrl"] as? String) ?? (raw["senderFaceURL"] as? String) ?? "",
            seq: (raw["seq"] as? Int64) ?? ((raw["seq"] as? NSNumber)?.int64Value ?? 0)
        )
    }

    static func contentFromElem(_ raw: [String: Any], contentType: Int) -> String {
        switch contentType {
        case ContentTypes.text, ContentTypes.atText, ContentTypes.advancedText:
            for key in ["textElem", "atTextElem", "advancedTextElem"] {
                if let obj = raw[key] as? [String: Any] {
                    if let t = obj["content"] as? String, !t.isEmpty { return t }
                    if let t = obj["text"] as? String, !t.isEmpty { return t }
                }
            }
        default:
            break
        }
        let elemKey: String
        switch contentType {
        case ContentTypes.picture: elemKey = "pictureElem"
        case ContentTypes.voice: elemKey = "soundElem"
        case ContentTypes.video: elemKey = "videoElem"
        case ContentTypes.file: elemKey = "fileElem"
        case ContentTypes.location: elemKey = "locationElem"
        case ContentTypes.quote: elemKey = "quoteElem"
        case ContentTypes.merger: elemKey = "mergeElem"
        case ContentTypes.card: elemKey = "cardElem"
        case ContentTypes.custom: elemKey = "customElem"
        case ContentTypes.voiceCall, ContentTypes.videoCall: elemKey = "callRecordElem"
        default: elemKey = ""
        }
        if !elemKey.isEmpty, let obj = raw[elemKey] as? [String: Any],
           let data = try? JSONSerialization.data(withJSONObject: obj),
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        for key in ["textElem", "atTextElem", "pictureElem", "videoElem", "soundElem", "fileElem"] {
            if let obj = raw[key] as? [String: Any] {
                for field in ["content", "text", "sourcePath", "videoPath", "soundPath", "filePath"] {
                    if let v = obj[field] as? String, !v.isEmpty { return v }
                }
            }
        }
        return ""
    }
}
