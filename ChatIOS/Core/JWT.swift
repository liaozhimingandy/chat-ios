import Foundation

/// AIM Token（JWT）只读解析。签名由服务端校验，客户端只用来读取身份与过期时间，
/// 不用于任何权限判断之外的逻辑。
enum JWT {
    struct Claims {
        var userID: String = ""
        var platformID: Int = 0
        var expiresAtMs: Int64 = 0
        var raw: [String: Any] = [:]
    }

    static func normalize(_ token: String) -> String {
        var t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.lowercased().hasPrefix("bearer ") {
            t = String(t.dropFirst(7)).trimmingCharacters(in: .whitespaces)
        }
        return t
    }

    static func payload(_ token: String) -> [String: Any]? {
        let normalized = normalize(token)
        let parts = normalized.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        guard let data = base64URLDecode(String(parts[1])) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func claims(_ token: String) -> Claims {
        guard let p = payload(token) else { return Claims() }
        var c = Claims()
        c.raw = p
        c.userID = (p["UserID"] as? String) ?? (p["userID"] as? String) ?? (p["sub"] as? String) ?? ""
        c.platformID = (p["PlatformID"] as? Int) ?? (p["platformID"] as? Int) ?? 0
        if let exp = p["exp"] as? NSNumber {
            c.expiresAtMs = exp.int64Value * 1000
        } else if let exp = p["ExpiresAt"] as? NSNumber {
            c.expiresAtMs = exp.int64Value
        }
        return c
    }

    static func userID(_ token: String) -> String { claims(token).userID }

    static func platformID(_ token: String) -> Int { claims(token).platformID }

    static func expiresAt(_ token: String) -> Int64 { claims(token).expiresAtMs }

    static func base64URLDecode(_ input: String) -> Data? {
        var s = input.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let remainder = s.count % 4
        if remainder > 0 { s += String(repeating: "=", count: 4 - remainder) }
        return Data(base64Encoded: s, options: [.ignoreUnknownCharacters])
    }
}
