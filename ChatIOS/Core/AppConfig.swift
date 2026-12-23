import Foundation

/// 服务器配置。Debug 包允许在「设置 → 服务器」里覆盖并持久化，Release 包只读取 Info.plist。
///
/// 生产环境四个对外域名（与 Android / 服务端发布表一致，统一使用 HTTPS/WSS）：
/// - HTTP API  `https://api.aim.alsoapp.com`
/// - WebSocket `wss://ws.aim.alsoapp.com`
/// - 文件      `https://file.aim.alsoapp.com`
/// - RTC       `https://rtc.aim.alsoapp.com`（LiveKit 客户端连接地址由服务端按 `wss://rtc.aim.alsoapp.com` 下发）
///
/// 其中 API 与 WebSocket 是客户端必须主动连接的入口；文件与 RTC 的实际地址由服务端下发
/// （上传接口返回文件 URL，RTC 房间与 Token 由信令返回），客户端不做拼接，
/// 这里只把它们作为环境标识保留下来，用于设置页展示与排障对照。
struct ServerConfig: Codable, Equatable, Sendable {
    var apiBaseURL: String
    var webSocketURL: String
    /// 文件服务域名（仅做环境标识与展示，上传 URL 由服务端返回）。
    var fileBaseURL: String?
    /// RTC 域名（仅做环境标识与展示，房间/Token 由服务端签发）。
    var rtcBaseURL: String?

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
/// 说明：生产服务统一使用 HTTPS/WSS，根证书内嵌在 App（Resources/root.crt）；
/// Debug 默认同样指向这组域名，并额外保留 localhost 的本地调试例外；地址从 Info.plist / Info-Debug.plist 读取。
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

    /// 当前 Release/Debug 均使用发布表中的 HTTPS/WSS 域名；Debug 仍可在设置页覆盖。
    static var defaultServerConfig: ServerConfig {
        ServerConfig(
            apiBaseURL: info["AimAPIBaseURL"] as? String ?? "https://api.aim.alsoapp.com",
            webSocketURL: info["AimWebSocketURL"] as? String ?? "wss://ws.aim.alsoapp.com",
            fileBaseURL: info["AimFileBaseURL"] as? String ?? "https://file.aim.alsoapp.com",
            rtcBaseURL: info["AimRTCBaseURL"] as? String ?? "https://rtc.aim.alsoapp.com"
        )
    }

    /// App 内置根证书 PEM（Resources/root.crt，来源 chat/ca/root.crt），注入 Go Core 的 `tlsCaPem`。
    static var bundledRootCAPem: String? {
        guard let url = Bundle.main.url(forResource: "root", withExtension: "crt"),
              let pem = try? String(contentsOf: url, encoding: .utf8),
              !pem.isEmpty
        else { return nil }
        return pem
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
