import Foundation

/// 邀请链接 / 裸 token 的本地校验结果。
enum InviteParseResult: Equatable {
    case valid(token: String, canonicalURL: String)
    case invalid(String)

    var token: String? {
        if case .valid(let token, _) = self { return token }
        return nil
    }

    var errorText: String? {
        if case .invalid(let reason) = self { return reason }
        return nil
    }
}

/// 邀请二维码内容的本地严格校验，规则与 AIM SDK Core 的 `qr.ParseInviteToken` 保持一致：
///
/// - 只接受 https 官方域名（`im.alsoapp.com` / `aim.alsoapp.com` / `www.alsoapp.com` / `alsoapp.com`）
/// - 路径必须是 `/invite/{token}`，最多允许一个尾斜杠
/// - token 必须是 43 位 Base64URL（32 字节随机数的无填充编码）
/// - 拒绝 `aim-qr://`、`aim://`、`http://`、非白名单域名、端口、userinfo、额外路径
///
/// 本地校验只用来尽早拦掉垃圾二维码：真实资料、有效期、撤销与剩余次数一律由
/// `im.resolveInvite` 向服务端确认。
enum InviteQrParser {
    static let officialHost = "im.alsoapp.com"
    static let officialHosts: Set<String> = ["aim.alsoapp.com", "www.alsoapp.com", "im.alsoapp.com", "alsoapp.com"]

    private static let tokenCharacters = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")

    static func buildInviteURL(_ token: String) -> String {
        "https://\(officialHost)/invite/\(token)/"
    }

    static func token(in raw: String) -> String? {
        parse(raw).token
    }

    static func parse(_ raw: String) -> InviteParseResult {
        let input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if input.isEmpty { return .invalid("二维码内容为空") }

        let lower = input.lowercased()
        if lower.hasPrefix("aim-qr://") {
            return .invalid("旧版 aim-qr:// 二维码已停用，请使用新版 AIM 邀请二维码")
        }
        if lower.hasPrefix("aim://") {
            return .invalid("不是 AIM 邀请二维码")
        }

        // 纯路径形式：/invite/<token>
        if input.hasPrefix("/") {
            if input.contains("?") || input.contains("#") {
                return .invalid("邀请链接路径格式无效")
            }
            guard let pathToken = tokenInPath(input) else {
                return .invalid("邀请链接路径必须为 /invite/{token}")
            }
            return .valid(token: pathToken, canonicalURL: buildInviteURL(pathToken))
        }

        if lower.contains("://") || input.hasPrefix("//") {
            if input.hasPrefix("//") { return .invalid("邀请链接必须使用 HTTPS") }
            guard let components = URLComponents(string: input) else {
                return .invalid("邀请链接格式无效")
            }
            guard (components.scheme ?? "").lowercased() == "https" else {
                return .invalid("邀请链接必须使用 HTTPS")
            }
            if let user = components.user, !user.isEmpty {
                return .invalid("邀请链接不能包含用户信息")
            }
            guard let host = components.host?.lowercased(), !host.isEmpty else {
                return .invalid("邀请链接缺少域名")
            }
            if components.port != nil { return .invalid("邀请链接不能包含端口") }
            guard officialHosts.contains(host) else {
                return .invalid("不是 AIM 官方邀请链接")
            }
            guard let pathToken = tokenInPath(components.path) else {
                return .invalid("邀请链接路径必须为 /invite/{token}")
            }
            return .valid(token: pathToken, canonicalURL: buildInviteURL(pathToken))
        }

        if isToken(input) {
            return .valid(token: input, canonicalURL: buildInviteURL(input))
        }
        return .invalid("不是有效的 AIM 邀请二维码")
    }

    private static func tokenInPath(_ path: String) -> String? {
        guard path.hasPrefix("/invite/") else { return nil }
        var rest = String(path.dropFirst("/invite/".count))
        if rest.hasSuffix("/") { rest.removeLast() }
        guard !rest.isEmpty, !rest.contains("/") else { return nil }
        return isToken(rest) ? rest : nil
    }

    private static func isToken(_ value: String) -> Bool {
        value.count == 43 && value.allSatisfy { tokenCharacters.contains($0) }
    }
}
