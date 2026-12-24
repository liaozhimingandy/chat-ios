import Foundation
import SwiftUI
import UIKit

/// 媒体 URL 归一化。
///
/// 服务端早期用请求 Host 拼接媒体地址（aim-server internal/api/third.go），
/// 历史消息里因此存在 `http://192.168.0.105:10002/object/...`、`http://localhost:10002/...`
/// 这类"入口污染"地址。iOS 端在渲染前统一改写为当前配置的 API origin，
/// 保证换网络（4G / 其他 Wi-Fi）后老消息里的图片、视频封面、语音、文件仍然可看。
///
/// 公网 URL 原样返回；只改 `/object/` 路径，避免破坏用户本来就正确的地址。
enum AimMediaUrl {
    /// 当前生效的 API Base：Debug 覆盖值优先，其次 Info.plist 里的生产域名。
    static var currentApiBase: String {
        if let data = UserDefaults.standard.data(forKey: "settings.debug.server"),
           let cfg = try? JSONDecoder().decode(ServerConfig.self, from: data),
           !cfg.apiBaseURL.isEmpty {
            return cfg.apiBaseURL
        }
        return (Bundle.main.infoDictionary?["AimAPIBaseURL"] as? String) ?? "https://api.aim.alsoapp.com"
    }

    static func normalize(_ raw: String, apiBase: String = AimMediaUrl.currentApiBase) -> String {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return "" }
        if value.hasPrefix("file://") || value.hasPrefix("assets-library://") || value.hasPrefix("ph://") { return value }
        var base = apiBase.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        if value.hasPrefix("/") { return base.isEmpty ? value : base + value }
        guard let range = value.range(of: "://") else {
            return base.isEmpty ? value : base + "/" + value
        }
        let afterScheme = range.upperBound
        let rest = value[afterScheme...]
        let hostPart = rest.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        let host = (hostPart.split(separator: ":").first.map(String.init) ?? "").lowercased()
        let pathStart = rest.firstIndex(of: "/").map { rest[$0...] } ?? ""
        let path = String(pathStart)

        guard isInternalHost(host), path.hasPrefix("/object/"), !base.isEmpty, base.contains("://") else {
            return value
        }
        var origin = base
        if let slash = origin.range(of: "/", range: origin.range(of: "://")!.upperBound..<origin.endIndex) {
            origin = String(origin[..<slash.lowerBound])
        }
        return origin + path
    }

    static func url(_ raw: String, apiBase: String = AimMediaUrl.currentApiBase) -> URL? {
        let normalized = normalize(raw, apiBase: apiBase)
        return normalized.isEmpty ? nil : URL(string: normalized)
    }

    private static func isInternalHost(_ host: String) -> Bool {
        if host == "localhost" || host == "127.0.0.1" || host == "0.0.0.0" || host == "::1" { return true }
        if host == "host.docker.internal" || host == "gateway.docker.internal" { return true }
        if host.hasSuffix(".local") || host.hasSuffix(".internal") || host.hasSuffix(".lan") { return true }
        let parts = host.split(separator: ".")
        if parts.count == 4, let a = Int(parts[0]), let b = Int(parts[1]) {
            if a == 10 { return true }
            if a == 172 && (16...31).contains(b) { return true }
            if a == 192 && b == 168 { return true }
            if a == 169 && b == 254 { return true }
            if a == 100 && (64...127).contains(b) { return true }
            return false
        }
        // 无点号的裸主机名基本都是容器名（rustfs、prod-aim-server-api-01 等）。
        return !host.contains(".")
    }
}

/// 带 AIM 私有 CA 信任链的图片加载器。
///
/// SwiftUI 的 `AsyncImage` 固定使用系统共享 URLSession，无法注入内置根证书，
/// 内网自签域名下的图片会加载失败。这里用独立的 URLSession（复用 AimServerTrustDelegate，
/// 系统 CA + 内置 root.crt，不跳过校验）配合内存缓存，接口形态保持与 AsyncImage 一致。
final class AimImageStore: @unchecked Sendable {
    static let shared = AimImageStore()

    private let session: URLSession
    private let cache = NSCache<NSURL, UIImage>()
    private let lock = NSLock()
    private var inflight: [URL: Task<UIImage?, Never>] = [:]

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 60
        config.requestCachePolicy = .returnCacheDataElseLoad
        session = URLSession(configuration: config,
                             delegate: AimServerTrustDelegate.shared,
                             delegateQueue: nil)
        cache.countLimit = 300
    }

    func cached(_ url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)
    }

    func image(for url: URL) async -> UIImage? {
        if let hit = cached(url) { return hit }
        lock.lock()
        if let existing = inflight[url] {
            lock.unlock()
            return await existing.value
        }
        let task = Task<UIImage?, Never> { [session] in
            do {
                let (data, response) = try await session.data(from: url)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                      let image = UIImage(data: data) else { return nil }
                return image
            } catch {
                return nil
            }
        }
        inflight[url] = task
        lock.unlock()
        let image = await task.value
        lock.lock()
        inflight[url] = nil
        lock.unlock()
        if let image { cache.setObject(image, forKey: url as NSURL) }
        return image
    }
/// 下载原始数据（视频/文件保存用），复用同一条带内置根证书信任的会话。
    func data(for url: URL) async -> Data? {
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            return data
        } catch {
            return nil
        }
    }
}

/// 与 `AsyncImage` 用法对齐的图片视图（支持 `{ phase in ... }` 写法）。
/// 图片加载阶段。
/// 刻意定义在顶层而不是 `AimAsyncImage<Content>` 内部：嵌套时参数类型会变成
/// `(AimAsyncImage<Content>.Phase) -> Content`，Swift 必须先确定 `Content` 才能确定
/// `Phase`，而 `Content` 又要由闭包体推断，于是所有调用点都报
/// "generic parameter 'Content' could not be inferred"（SwiftUI 的 `AsyncImagePhase`
/// 同样是顶层类型）。
enum AimImagePhase {
    case empty
    case success(Image)
    case failure
}

struct AimAsyncImage<Content: View>: View {
    typealias Phase = AimImagePhase

    let url: URL?
    private let content: (AimImagePhase) -> Content
    @State private var phase: AimImagePhase = .empty

    init(url: URL?, @ViewBuilder content: @escaping (AimImagePhase) -> Content) {
        self.url = url
        self.content = content
        if let url, let hit = AimImageStore.shared.cached(url) {
            _phase = State(initialValue: .success(Image(uiImage: hit)))
        }
    }

    var body: some View {
        content(phase)
            .task(id: url) {
                guard let url else {
                    phase = .empty
                    return
                }
                if let hit = AimImageStore.shared.cached(url) {
                    phase = .success(Image(uiImage: hit))
                    return
                }
                phase = .empty
                if let image = await AimImageStore.shared.image(for: url) {
                    phase = .success(Image(uiImage: image))
                } else {
                    phase = .failure
                }
            }
    }
}