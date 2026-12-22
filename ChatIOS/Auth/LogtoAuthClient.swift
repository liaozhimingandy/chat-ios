import AuthenticationServices
import Foundation

/// Logto profile（账户中心 userinfo）里我们关心的字段。
struct LogtoProfile: Equatable, Sendable {
    var nickname: String
    var avatarURL: String
}

struct LogtoTokens: Codable, Equatable, Sendable {
    var accessToken: String
    var refreshToken: String
    var idToken: String
    var expiresAtMs: Int64

    var isExpired: Bool {
        expiresAtMs > 0 && expiresAtMs <= Int64(Date().timeIntervalSince1970 * 1000) + 30_000
    }
}

private struct OIDCDiscovery: Decodable {
    let authorizationEndpoint: String
    let tokenEndpoint: String
    let userinfoEndpoint: String?
    let endSessionEndpoint: String?

    enum CodingKeys: String, CodingKey {
        case authorizationEndpoint = "authorization_endpoint"
        case tokenEndpoint = "token_endpoint"
        case userinfoEndpoint = "userinfo_endpoint"
        case endSessionEndpoint = "end_session_endpoint"
    }
}

private struct TokenResponse: Decodable {
    let accessToken: String
    let refreshToken: String?
    let idToken: String?
    let expiresIn: Int64?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case idToken = "id_token"
        case expiresIn = "expires_in"
    }
}

/// 账户中心登录：OIDC Authorization Code + PKCE，使用系统 `ASWebAuthenticationSession`
/// 承载登录页（不内嵌 WebView，符合 Apple 对第三方登录的要求）。
///
/// 登录成功后只把 Logto Access Token 交给 AIM Server 换取 AIM Token；
/// AIM 业务链路完全使用 AIM Token，不依赖 Logto。
@MainActor
final class LogtoAuthClient {
    private let http: HTTPClient
    private var discovery: OIDCDiscovery?
    private var anchorProvider: AnchorProvider?

    private let tokensAccount = "logto-tokens"

    init(http: HTTPClient = HTTPClient(timeout: 20)) {
        self.http = http
    }

    // MARK: - 对外接口

    var isAuthenticated: Bool { loadTokens() != nil }

    /// 打开账户中心登录页，成功后返回 Logto Access Token。
    func signIn(presentationAnchor: @escaping () -> ASPresentationAnchor) async throws -> String {
        let config = try await loadDiscovery()
        let verifier = PKCE.makeVerifier()
        let state = PKCE.randomState()
        let url = try authorizationURL(config: config, verifier: verifier, state: state)
        let callback = try await presentWebAuth(url: url, anchor: presentationAnchor)
        guard let parsed = PKCE.parseCallback(callback) else {
            throw AimError.auth("账户中心回调缺少授权码")
        }
        guard parsed.state == state else {
            throw AimError.auth("账户中心回调 state 校验失败，请重试")
        }
        let tokens = try await exchangeCode(code: parsed.code, verifier: verifier, config: config)
        saveTokens(tokens)
        return tokens.accessToken
    }

    /// 读取可用 Access Token；过期时用 Refresh Token 续期。
    func accessToken() async throws -> String {
        guard let stored = loadTokens() else {
            throw AimError.auth("尚未登录账户中心")
        }
        if !stored.isExpired { return stored.accessToken }
        return try await refresh(stored)
    }

    /// 从账户中心读取昵称/头像（拿不到就返回 nil，不影响 AIM 本身）。
    func fetchProfile() async -> LogtoProfile? {
        guard let token = try? await accessToken(), !token.isEmpty else { return nil }
        guard let config = try? await loadDiscovery(),
              let userinfo = config.userinfoEndpoint,
              let url = URL(string: userinfo) else { return nil }
        do {
            let response = try await http.send(url: url, method: "GET", bearer: token)
            guard let json = response.json else { return nil }
            let nickname = (json["name"] as? String)
                ?? (json["nickname"] as? String)
                ?? (json["username"] as? String)
                ?? (json["preferred_username"] as? String)
                ?? ""
            let avatar = (json["picture"] as? String) ?? (json["avatar"] as? String) ?? ""
            return LogtoProfile(nickname: nickname, avatarURL: avatar)
        } catch {
            return nil
        }
    }

    /// 退出账户中心：清空本地 Logto 令牌（服务端会话由 Logto 自身过期策略处理）。
    func signOut() {
        Keychain.delete(account: tokensAccount)
    }

    // MARK: - 内部实现

    private func authorizationURL(config: OIDCDiscovery, verifier: String, state: String) throws -> URL {
        guard var components = URLComponents(string: config.authorizationEndpoint) else {
            throw AimError.state("账户中心授权地址无效")
        }
        var items = components.queryItems ?? []
        items.append(contentsOf: [
            URLQueryItem(name: "client_id", value: AppConfig.logtoClientID),
            URLQueryItem(name: "redirect_uri", value: AppConfig.logtoRedirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: AppConfig.logtoScopes.joined(separator: " ")),
            URLQueryItem(name: "code_challenge", value: PKCE.challenge(for: verifier)),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "prompt", value: "consent"),
        ])
        components.queryItems = items
        guard let url = components.url else { throw AimError.state("账户中心授权地址无效") }
        return url
    }

    private func presentWebAuth(url: URL, anchor: @escaping () -> ASPresentationAnchor) async throws -> URL {
        let provider = AnchorProvider(anchor: anchor)
        anchorProvider = provider
        defer { anchorProvider = nil }
        return try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: url,
                callbackURLScheme: AppConfig.authURLScheme
            ) { callbackURL, error in
                if let error {
                    let ns = error as NSError
                    if ns.domain == ASWebAuthenticationSessionError.errorDomain,
                       ns.code == ASWebAuthenticationSessionError.canceledLogin.rawValue {
                        continuation.resume(throwing: AimError.cancelled)
                    } else {
                        continuation.resume(throwing: AimError.auth("账户中心登录失败：\(error.localizedDescription)"))
                    }
                    return
                }
                guard let callbackURL else {
                    continuation.resume(throwing: AimError.auth("账户中心未返回回调地址"))
                    return
                }
                continuation.resume(returning: callbackURL)
            }
            session.presentationContextProvider = provider
            session.prefersEphemeralWebBrowserSession = false
            if !session.start() {
                continuation.resume(throwing: AimError.auth("无法启动账户中心登录页"))
            }
        }
    }

    private func loadDiscovery() async throws -> OIDCDiscovery {
        if let discovery { return discovery }
        let url = AppConfig.logtoEndpoint.appendingPathComponent(".well-known/openid-configuration")
        let response = try await http.send(url: url, method: "GET")
        guard let parsed = try? JSONDecoder().decode(OIDCDiscovery.self, from: response.body) else {
            throw AimError.network("无法读取账户中心 OIDC 配置")
        }
        discovery = parsed
        return parsed
    }

    private func exchangeCode(code: String, verifier: String, config: OIDCDiscovery) async throws -> LogtoTokens {
        guard let url = URL(string: config.tokenEndpoint) else {
            throw AimError.state("账户中心 Token 地址无效")
        }
        let form: [String: String] = [
            "grant_type": "authorization_code",
            "client_id": AppConfig.logtoClientID,
            "code": code,
            "redirect_uri": AppConfig.logtoRedirectURI,
            "code_verifier": verifier,
        ]
        return try await postToken(url: url, form: form)
    }

    private func refresh(_ tokens: LogtoTokens) async throws -> String {
        guard !tokens.refreshToken.isEmpty else {
            throw AimError.auth("账户中心登录已过期，请重新登录")
        }
        let config = try await loadDiscovery()
        guard let url = URL(string: config.tokenEndpoint) else {
            throw AimError.state("账户中心 Token 地址无效")
        }
        let form: [String: String] = [
            "grant_type": "refresh_token",
            "client_id": AppConfig.logtoClientID,
            "refresh_token": tokens.refreshToken,
        ]
        let refreshed = try await postToken(url: url, form: form, fallbackRefreshToken: tokens.refreshToken)
        saveTokens(refreshed)
        return refreshed.accessToken
    }

    private func postToken(url: URL, form: [String: String], fallbackRefreshToken: String = "") async throws -> LogtoTokens {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form
            .map { key, value in
                let encoded = value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value
                return "\(key)=\(encoded)"
            }
            .joined(separator: "&")
            .data(using: .utf8)

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                let snippet = String(data: data.prefix(200), encoding: .utf8) ?? ""
                throw AimError.auth("账户中心换取 Token 失败：\(snippet)")
            }
            let decoded = try JSONDecoder().decode(TokenResponse.self, from: data)
            let expires = decoded.expiresIn ?? 3600
            return LogtoTokens(
                accessToken: decoded.accessToken,
                refreshToken: decoded.refreshToken ?? fallbackRefreshToken,
                idToken: decoded.idToken ?? "",
                expiresAtMs: Int64(Date().timeIntervalSince1970 * 1000) + expires * 1000
            )
        } catch let error as AimError {
            throw error
        } catch {
            throw AimError.network("账户中心网络异常：\(error.localizedDescription)")
        }
    }

    private func saveTokens(_ tokens: LogtoTokens) {
        guard let data = try? JSONEncoder().encode(tokens) else { return }
        Keychain.set(data, account: tokensAccount)
    }

    private func loadTokens() -> LogtoTokens? {
        guard let data = Keychain.get(account: tokensAccount) else { return nil }
        return try? JSONDecoder().decode(LogtoTokens.self, from: data)
    }
}

private final class AnchorProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let anchor: () -> ASPresentationAnchor

    init(anchor: @escaping () -> ASPresentationAnchor) {
        self.anchor = anchor
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        anchor()
    }
}
