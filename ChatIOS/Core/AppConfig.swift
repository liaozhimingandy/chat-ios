import Foundation

/// 服务器配置。Debug 包允许在「设置 → 服务器」里覆盖并持久化，Release 包只读取 Info.plist。
struct ServerConfig: Codable, Equatable, Sendable {
    var apiBaseURL: String
    var webSocketURL: String

    var apiURL: URL? { URL(string: apiBaseURL) }
    var wsURL: URL? { URL(string: webSocketURL) }

    func endpoint(_ path: String) -> URL? {
        var base = apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        return URL(string: base + path)
    }

    var isSecure: Bool {
        apiBaseURL.lowercased().hasPrefix("https://") && webSocketURL.lowercased().hasPrefix("wss://")
    }
}

/// 应用级配置：版本号、Logto 客户端参数、默认服务器地址。
///
/// 说明：Release 只允许 HTTPS/WSS；Debug 默认指向本地 AIM Server（与 Android debug 构建一致），
/// 但不在代码里写死，而是从 Info-Debug.plist 读取，便于 CI/本地按需替换。
enum AppConfig {
    static let appName = "AIM"

    static var info: [String: Any] {
        Bundle.main.infoDictionary ?? [:]
    }

    static var appVersion: String {
        info["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    static var buildNumber: String {
        info["CFBundleVersion"] as? String ?? "0"
    }

    static var versionDisplay: String {
        "\(appVersion) (\(buildNumber))"
    }

    static var bundleIdentifier: String {
        info["CFBundleIdentifier"] as? String ?? "com.alsoapp.aim"
    }

    /// Release：仅 HTTPS/WSS。Debug：允许 Info-Debug.plist 里的本地 http/ws。
    static var defaultServerConfig: ServerConfig {
        ServerConfig(
            apiBaseURL: info["AimAPIBaseURL"] as? String ?? "https://api-im.alsoapp.com",
            webSocketURL: info["AimWebSocketURL"] as? String ?? "wss://api-ws.alsoapp.com"
        )
    }

    // MARK: - 账户中心（Logto，OIDC + PKCE）

    /// 账户中心部署地址（与 Android 端一致的 Logto 实例）。
    static let logtoEndpoint = URL(string: "https://account.alsoapp.com/")!

    /// 移动端 Logto Application。iOS 需要单独登记一个 Native Application，
    /// 并把下面的 `logtoRedirectURI` 逐字符填进 Logto 控制台的 Redirect URI，App ID 通过 Info.plist 注入。
    static var logtoClientID: String {
        info["AimLogtoClientID"] as? String ?? "tgepy9wjp0tufuwnkl4o7"
    }

    /// OIDC 自定义 scheme，由 bundle id 派生：`<bundle id>.auth.logto`。
    ///
    /// 与 Info.plist 里 `CFBundleURLSchemes` 的 `$(PRODUCT_BUNDLE_IDENTIFIER).auth.logto`
    /// 是同一个值——这样改包名时 scheme 自动跟着变，不会出现"包名换了、登录回调还是旧 scheme"。
    static var authURLScheme: String {
        "\(bundleIdentifier).auth.logto"
    }

    /// OIDC 回调地址。必须与 Logto 控制台登记的 Redirect URI 逐字符一致。
    static var logtoRedirectURI: String {
        "\(authURLScheme)://callback"
    }

    static let logtoScopes = ["openid", "profile", "offline_access"]

    // MARK: - AIM Server 平台参数

    /// msggateway 会校验 WebSocket 的 platformID 与 AIM Token 的 PlatformID claim 一致。
    /// Android 端从 Token claim 里读取；iOS 同样优先使用 Token 里的值，读不到时回退 5（iOS）。
    static let defaultIOSPlatformID: Int32 = 5

    static let systemType = "iOS"
    static let deviceType = "ios"
    static let platform = "ios"
}
