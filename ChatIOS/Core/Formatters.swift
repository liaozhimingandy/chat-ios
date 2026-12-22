import Foundation

enum Formatters {
    static let calendar = Calendar.current

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let monthDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 HH:mm"
        return f
    }()

    private static let yearFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy年M月d日"
        return f
    }()

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoFormatterNoFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    /// 会话列表时间（参考微信）：今天显示时分，昨天显示“昨天”，一周内显示星期，更早显示日期。
    static func conversationTime(_ millis: Int64, now: Date = Date()) -> String {
        guard millis > 0 else { return "" }
        let date = Date(timeIntervalSince1970: Double(millis) / 1000)
        if calendar.isDateInToday(date) { return timeFormatter.string(from: date) }
        if calendar.isDateInYesterday(date) { return "昨天" }
        if let days = calendar.dateComponents([.day], from: date, to: now).day, days < 7 {
            return weekdayName(date)
        }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            let f = DateFormatter()
            f.locale = Locale(identifier: "zh_CN")
            f.dateFormat = "M/d"
            return f.string(from: date)
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy/M/d"
        return f.string(from: date)
    }

    static func weekdayName(_ date: Date) -> String {
        let names = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let idx = calendar.component(.weekday, from: date) - 1
        return (idx >= 0 && idx < names.count) ? names[idx] : ""
    }

    /// 聊天页日期分割线。
    static func chatTimestamp(_ millis: Int64, now: Date = Date()) -> String {
        guard millis > 0 else { return "" }
        let date = Date(timeIntervalSince1970: Double(millis) / 1000)
        if calendar.isDateInToday(date) { return timeFormatter.string(from: date) }
        if calendar.isDateInYesterday(date) { return "昨天 " + timeFormatter.string(from: date) }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return monthDayFormatter.string(from: date)
        }
        return yearFormatter.string(from: date)
    }

    static func duration(_ seconds: Int64) -> String {
        let s = max(0, seconds)
        if s < 60 { return "\(s)″" }
        let m = s / 60
        let r = s % 60
        if m < 60 { return String(format: "%d:%02d", m, r) }
        return String(format: "%d:%02d:%02d", m / 60, m % 60, r)
    }

    static func clock(_ seconds: Int64) -> String {
        let s = max(0, seconds)
        return String(format: "%02d:%02d", s / 60, s % 60)
    }

    static func fileSize(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 B" }
        let units = ["B", "KB", "MB", "GB"]
        var value = Double(bytes)
        var idx = 0
        while value >= 1024 && idx < units.count - 1 {
            value /= 1024
            idx += 1
        }
        return idx == 0 ? "\(Int(value)) B" : String(format: "%.1f %@", value, units[idx])
    }

    /// 服务端返回的时间字符串（RFC3339 / 带毫秒）转本地可读文案；解析失败原样返回。
    static func serverTime(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let date = isoFormatter.date(from: trimmed) ?? isoFormatterNoFraction.date(from: trimmed)
        guard let date else { return trimmed }
        if calendar.isDateInToday(date) { return "今天 " + timeFormatter.string(from: date) }
        return monthDayFormatter.string(from: date)
    }

    static func lastActive(_ raw: String) -> String {
        let t = serverTime(raw)
        return t.isEmpty ? "" : "最近活跃 \(t)"
    }

    /// 群成员姓名拼接：超过 4 个用“等 N 人”。
    static func memberSummary(_ names: [String], total: Int) -> String {
        let valid = names.filter { !$0.isEmpty }
        guard !valid.isEmpty else { return total > 0 ? "\(total) 人" : "" }
        if valid.count <= 4 { return valid.joined(separator: "、") }
        return valid.prefix(4).joined(separator: "、") + " 等 \(max(total, valid.count)) 人"
    }
}
