import SwiftUI

/// 聊天记录搜索的筛选维度（与 Android `HistoryFilter` 一致）。
enum HistoryFilter: String, CaseIterable, Identifiable {
    case all
    case media
    case file
    case link

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "全部"
        case .media: return "图片视频"
        case .file: return "文件"
        case .link: return "链接"
        }
    }

    var systemImage: String {
        switch self {
        case .all: return "text.magnifyingglass"
        case .media: return "photo.on.rectangle"
        case .file: return "folder"
        case .link: return "link"
        }
    }
}

extension ChatMessage {
    /// 搜索用文本：把各类消息的可读部分摊平成一段字符串。
    ///
    /// 与 Android `MessageRepository.searchableText()` 口径一致——图片/视频/文件用文件名，
    /// 语音与表情退化成固定中文标签，避免把内部 JSON（URL、size、mime）当成正文搜出来。
    var searchableText: String {
        switch body {
        case .text(let text):
            return text
        case .atText(let text, _, _, let quotedText):
            return quotedText.isEmpty ? text : "\(text) \(quotedText)"
        case .quote(let text, _, let quotedText):
            return "\(text) \(quotedText)".trimmingCharacters(in: .whitespaces)
        case .image(_, _, _, _, let name):
            return name
        case .video(_, _, _, let name):
            return name
        case .file(_, let name, _, _):
            return name
        case .voice:
            return "语音"
        case .location(let body):
            return body.title
        case .card(_, let nickname, _):
            return nickname
        case .merge(let title, _, _):
            return title
        case .sticker:
            return "表情"
        case .callRecord(_, let video, _, _, _, _):
            return video ? "视频通话" : "语音通话"
        case .notice(let label, let detail):
            return detail.isEmpty ? label : "\(label) \(detail)"
        case .unsupported(_, let text):
            return text
        }
    }

    /// 是否包含链接（筛选「链接」用）。只看正文里的 http(s)，不看内部存储路径。
    var containsLink: Bool {
        let lowercased = searchableText.lowercased()
        return lowercased.contains("http://") || lowercased.contains("https://")
    }

    func matches(_ filter: HistoryFilter) -> Bool {
        switch filter {
        case .all:
            return true
        case .media:
            return contentType == ContentTypes.picture || contentType == ContentTypes.video
        case .file:
            return contentType == ContentTypes.file
        case .link:
            return containsLink
        }
    }

    /// 把正文里命中的关键词标成强调色（找不到关键词时原样返回）。
    func highlighted(_ keyword: String) -> AttributedString {
        let text = searchableText
        var attributed = AttributedString(text)
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return attributed }

        let source = text as NSString
        var searchRange = NSRange(location: 0, length: source.length)
        while searchRange.length > 0 {
            let found = source.range(of: trimmed, options: [.caseInsensitive], range: searchRange)
            if found.location == NSNotFound { break }
            if let stringRange = Range(found, in: text),
               let lower = AttributedString.Index(stringRange.lowerBound, within: attributed),
               let upper = AttributedString.Index(stringRange.upperBound, within: attributed) {
                attributed[lower..<upper].foregroundColor = .accentColor
                attributed[lower..<upper].inlinePresentationIntent = .stronglyEmphasized
            }
            let next = found.location + max(found.length, 1)
            if next >= source.length { break }
            searchRange = NSRange(location: next, length: source.length - next)
        }
        return attributed
    }
}
