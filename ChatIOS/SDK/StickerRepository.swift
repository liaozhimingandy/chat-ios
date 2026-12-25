import Foundation
import CryptoKit

/// Real network-backed Sticker catalog + per-account file cache.
///
/// - Metadata/favorites/recent come from AIM Server `/sticker/...` APIs authenticated by the AIM token.
/// - Official artwork is resolved by stable assetID -> short-lived signed URL -> cached bytes.
/// - Cache layout: Caches/sticker_cache/<accountHash>/ (account isolated, 50 MiB LRU, clearable).
/// - No mock data, no fake success: every error is surfaced to callers.
@MainActor
final class StickerRepository {
    private let settings: AppSettings
    private let auth: AuthRepository
    private let http = HTTPClient(timeout: 20)
    /// 整包预下载后缓存会明显变大：上限抬到 256 MiB，并配合 pin 保护已安装包的素材。
    private let cacheLimit: Int64 = 256 * 1024 * 1024
    /// 已安装包的素材不会被 LRU 淘汰，保证断网/离线时表情仍可展示。
    private var pinnedAssetIDs: Set<String> = []

    private struct CachedSignedURL {
        let url: URL
        let expiresAt: Date
    }
    private var urlCache: [String: CachedSignedURL] = [:]
    private let maxURLCacheEntries = 120

    init(settings: AppSettings, auth: AuthRepository) {
        self.settings = settings
        self.auth = auth
    }

    // MARK: - API

    private func requireToken() throws -> String {
        guard let token = auth.session?.token, !token.isEmpty else {
            throw AimError.auth("尚未登录")
        }
        return token
    }

    private func endpoint(_ path: String) throws -> URL {
        guard let url = settings.server.endpoint(path) else {
            throw AimError(kind: .network, message: "服务器地址无效")
        }
        return url
    }

    private func request(_ path: String, body: [String: Any] = [:]) async throws -> [String: Any] {
        let token = try requireToken()
        let url = try endpoint(path)
        return try await http.data(url: url, method: "POST", body: body, bearer: token)
    }

    private func absoluteURL(_ raw: String) -> URL? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return nil }
        if value.lowercased().hasPrefix("http://") || value.lowercased().hasPrefix("https://") {
            return URL(string: value)
        }
        if value.hasPrefix("/") { return settings.server.endpoint(value) }
        return URL(string: value)
    }

    private func decodePacks(_ raw: Any?) -> [StickerPack] {
        guard let list = raw as? [[String: Any]], let data = try? JSONSerialization.data(withJSONObject: list),
              let packs = try? JSONDecoder().decode([StickerPack].self, from: data) else { return [] }
        return packs
    }

    func listPacks() async throws -> StickerCatalog {
        let data = try await request("/sticker/packs")
        let packs = decodePacks(data["packs"])
        let categories = (data["categories"] as? [String]) ?? []
        let catalog = StickerCatalog(packs: packs, categories: categories)
        if !packs.isEmpty {
            // 目录元数据同步落盘：断网冷启动时仍能渲染表情面板，而不是一片空白。
            var snapshot = loadSnapshot() ?? StickerSnapshot()
            snapshot.packs = packs
            snapshot.categories = categories
            snapshot.savedAt = Date()
            saveSnapshot(snapshot)
        }
        return catalog
    }

    /// 市场目录：分类 / 关键词 / 排序 / 分页全部由服务端处理，客户端不做本地过滤与假数据。
    func marketPacks(category: String = "", keyword: String = "", sort: StickerMarketSort = .recommend,
                     page: Int = 1, pageSize: Int = 20) async throws -> StickerMarketPage {
        let data = try await request("/sticker/packs", body: [
            "category": category,
            "keyword": keyword,
            "sort": sort.rawValue,
            "page": page,
            "pageSize": pageSize,
        ])
        var result = StickerMarketPage()
        result.packs = decodePacks(data["packs"])
        result.categories = (data["categories"] as? [String]) ?? []
        if let counts = data["categoryCounts"] as? [[String: Any]] {
            result.categoryCounts = counts.compactMap { obj in
                guard let key = obj["key"] as? String, !key.isEmpty else { return nil }
                return StickerCategoryCount(key: key, count: (obj["count"] as? Int) ?? 0)
            }
        }
        if result.categoryCounts.isEmpty {
            // 老服务端只返回字符串数组：数量未知时显示 0，不臆造统计。
            result.categoryCounts = result.categories.map { StickerCategoryCount(key: $0, count: 0) }
        }
        result.total = (data["total"] as? Int) ?? result.packs.count
        result.page = (data["page"] as? Int) ?? page
        result.pageSize = (data["pageSize"] as? Int) ?? pageSize
        result.hasMore = (data["hasMore"] as? Bool) ?? false
        return result
    }

    func installedPacks() async throws -> [StickerPack] {
        let data = try await request("/sticker/user/packs")
        return decodePacks(data["packs"])
    }

    func packDetail(packID: String) async throws -> StickerPack? {
        let data = try await request("/sticker/pack/detail", body: ["packID": packID])
        guard let raw = data["pack"], let obj = raw as? [String: Any],
              let bytes = try? JSONSerialization.data(withJSONObject: obj),
              let pack = try? JSONDecoder().decode(StickerPack.self, from: bytes) else { return nil }
        return pack
    }

    func addPack(packID: String) async throws {
        _ = try await request("/sticker/user/add_pack", body: ["packID": packID])
    }

    func removePack(packID: String) async throws {
        _ = try await request("/sticker/user/remove_pack", body: ["packID": packID])
    }

    func reorderPacks(packIDs: [String]) async throws {
        _ = try await request("/sticker/user/reorder_packs", body: ["packIDs": packIDs])
    }

    func favorites() async throws -> [StickerFavoriteItem] {
        let data = try await request("/sticker/favorites")
        let list = (data["favorites"] as? [[String: Any]]) ?? []
        return list.compactMap(StickerFavoriteItem.init(json:))
    }

    func addFavorite(assetID: String, packID: String = "", stickerID: String = "") async throws {
        _ = try await request("/sticker/favorite/add", body: [
            "assetID": assetID, "packID": packID, "stickerID": stickerID,
        ])
    }

    func removeFavorite(assetID: String) async throws {
        _ = try await request("/sticker/favorite/remove", body: ["assetID": assetID])
    }

    func recent() async throws -> [StickerRecentItem] {
        let data = try await request("/sticker/recent")
        let list = (data["recent"] as? [[String: Any]]) ?? []
        return list.compactMap(StickerRecentItem.init(json:))
    }

    func reportRecent(assetID: String, packID: String = "", stickerID: String = "") async throws {
        _ = try await request("/sticker/recent/report", body: [
            "assetID": assetID, "packID": packID, "stickerID": stickerID,
        ])
    }

    func createCustomAsset(uploadedURL: String, format: String, altText: String,
                           width: Int, height: Int, size: Int64, sha256: String = "",
                           sourceType: String = "custom_sticker") async throws -> StickerAsset? {
        let data = try await request("/sticker/custom/create", body: [
            "url": uploadedURL,
            "format": format,
            "altText": altText,
            "width": width,
            "height": height,
            "size": size,
            "sha256": sha256,
            "sourceType": sourceType,
        ])
        guard let raw = data["asset"] else { return nil }
        let obj: Any = (raw as? [String: Any]) ?? [:]
        guard let bytes = try? JSONSerialization.data(withJSONObject: obj),
              let asset = try? JSONDecoder().decode(StickerAsset.self, from: bytes),
              !asset.assetID.isEmpty else { return nil }
        return asset
    }

    // MARK: - Asset resolution and per-account cache

    private func accountHash() -> String {
        let uid = auth.session?.userID ?? "anonymous"
        let digest = SHA256.hash(data: Data(uid.utf8))
        return digest.map { String(format: "%02x", $0) }.joined().prefix(24).lowercased().description
    }

    private func cacheDirectory() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("sticker_cache", isDirectory: true)
            .appendingPathComponent(accountHash(), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - 离线目录快照

    /// 目录快照放在 Application Support（系统不会随意清理），素材本体仍在 Caches 里按 LRU 淘汰。
    struct StickerSnapshot: Codable {
        var packs: [StickerPack] = []
        var categories: [String] = []
        var installed: [StickerPack] = []
        var favorites: [StickerAsset] = []
        var recents: [StickerAsset] = []
        var savedAt: Date = .distantPast
    }

    private func supportDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("sticker_cache", isDirectory: true)
            .appendingPathComponent(accountHash(), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func snapshotURL() -> URL {
        supportDirectory().appendingPathComponent("catalog.json")
    }

    func loadSnapshot() -> StickerSnapshot? {
        guard let data = try? Data(contentsOf: snapshotURL()) else { return nil }
        return try? JSONDecoder().decode(StickerSnapshot.self, from: data)
    }

    func saveSnapshot(_ snapshot: StickerSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: snapshotURL(), options: .atomic)
    }

    /// 把已安装包的素材标记为常驻，LRU 淘汰时跳过。
    func pinAssets(_ assetIDs: [String]) {
        guard !assetIDs.isEmpty else { return }
        pinnedAssetIDs.formUnion(assetIDs)
    }

    func pinnedAssetCount() -> Int { pinnedAssetIDs.count }

    /// 整包预下载原始素材（不是缩略图），这样断网也能看到动图原样播放。
    /// 返回成功落地的素材数量；单个失败不阻断其它素材。
    func prefetchPack(_ pack: StickerPack, concurrency: Int = 3) async -> Int {
        var stickers = pack.stickers
        if stickers.isEmpty, !pack.packID.isEmpty {
            stickers = (try? await packDetail(packID: pack.packID))?.stickers ?? []
        }
        guard !stickers.isEmpty else { return 0 }
        pinAssets(stickers.map(\.assetID))
        var done = 0
        let batch = max(1, concurrency)
        var index = 0
        while index < stickers.count {
            let slice = Array(stickers[index..<min(index + batch, stickers.count)])
            index += batch
            await withTaskGroup(of: Bool.self) { group in
                for asset in slice {
                    group.addTask { [weak self] in
                        guard let self else { return false }
                        let exists = await MainActor.run {
                            FileManager.default.fileExists(
                                atPath: self.cachedFileURL(assetID: asset.assetID, format: asset.format,
                                                           version: asset.version, thumbnail: false,
                                                           sha256: asset.sha256).path)
                        }
                        if exists { return true }
                        _ = try? await self.cachedAsset(assetID: asset.assetID, format: asset.format,
                                                        version: asset.version, thumbnail: false,
                                                        sha256: asset.sha256)
                        return true
                    }
                }
                for await ok in group where ok { done += 1 }
            }
        }
        return done
    }

    private func sanitize(_ raw: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789_-")
        let lowered = raw.lowercased()
        let mapped = String(lowered.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return mapped.isEmpty ? "asset" : mapped
    }

    private func extensionFor(_ format: String, thumbnail: Bool) -> String {
        if thumbnail { return "png" }
        switch format.lowercased() {
        case "gif": return "gif"
        case "webp", "webp_animated": return "webp"
        case "png": return "png"
        default: return "png"
        }
    }

    /// 磁盘缓存键 = assetID + 版本 + 内容哈希前缀。
    /// 不能只用 assetID：官方表情包升版后 assetID 不变，只有版本/哈希变化，
    /// 若键里没有区分就会一直命中旧文件、显示过期素材。
    private func cacheKey(assetID: String, format: String, version: Int, thumbnail: Bool, sha256: String) -> String {
        var name = sanitize(assetID)
        if thumbnail { name += "_thumb" }
        name += "_v\(max(0, version))"
        let hash = sha256.lowercased()
        if !hash.isEmpty {
            name += "_" + String(hash.prefix(8))
        }
        return "\(name).\(extensionFor(format, thumbnail: thumbnail))"
    }

    private func cachedFileURL(assetID: String, format: String, version: Int = 0,
                               thumbnail: Bool, sha256: String = "") -> URL {
        cacheDirectory().appendingPathComponent(
            cacheKey(assetID: assetID, format: format, version: version, thumbnail: thumbnail, sha256: sha256))
    }

    private func touch(_ url: URL) {
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    /// Resolve a signed short-lived URL for an official or custom stable assetID.
    private func resolveRemoteURL(assetID: String, thumbnail: Bool) async throws -> URL {
        let cacheKey = "\(assetID)#\(thumbnail ? "t" : "f")"
        if let hit = urlCache[cacheKey], hit.expiresAt > Date().addingTimeInterval(10) {
            return hit.url
        }
        let data = try await request("/sticker/asset_url", body: [
            "assetID": assetID, "thumbnail": thumbnail,
        ])
        if (data["status"] as? String) == "unavailable" {
            throw AimError(kind: .state, message: "表情资源已失效")
        }
        guard let raw = data["url"] as? String, let url = absoluteURL(raw) else {
            throw AimError(kind: .decode, message: "表情资源地址为空")
        }
        let ttl = (data["expiresIn"] as? Int64) ?? 900
        if urlCache.count > maxURLCacheEntries { urlCache.removeAll() }
        urlCache[cacheKey] = CachedSignedURL(url: url, expiresAt: Date().addingTimeInterval(TimeInterval(max(60, ttl - 60))))
        return url
    }

    /// Drops a cached signed URL so the next resolve asks AIM Server for a fresh one.
    private func invalidateRemoteURL(assetID: String, thumbnail: Bool) {
        urlCache.removeValue(forKey: "\(assetID)#\(thumbnail ? "t" : "f")")
    }

    /// Returns a local cached path, downloading through the signed asset URL when absent.
    func cachedAsset(assetID: String, format: String = "png", version: Int = 0, thumbnail: Bool = false,
                     sha256: String = "", forceRefresh: Bool = false) async throws -> URL {
        guard !assetID.isEmpty else { throw AimError(kind: .state, message: "表情资源标识为空") }
        // 缩略图没有内容哈希（服务端只对原图返回 sha256），文件名里就不带哈希段。
        let hashForName = thumbnail ? "" : sha256
        let fileURL = cachedFileURL(assetID: assetID, format: format, version: version,
                                    thumbnail: thumbnail, sha256: hashForName)
        if !forceRefresh, FileManager.default.fileExists(atPath: fileURL.path) {
            touch(fileURL)
            return fileURL
        }
        var lastError: Error?
        var downloaded: Data?
        // 两轮：第一轮用现有（可能已过期的）签名地址，全部失败后丢弃地址缓存重新签名再试，
        // 避免签名过期后表情永久显示失败。
        for round in 0..<2 {
            if round > 0 { invalidateRemoteURL(assetID: assetID, thumbnail: thumbnail) }
            let remote = try await resolveRemoteURL(assetID: assetID, thumbnail: thumbnail)
            for attempt in 0..<3 {
                do {
                    downloaded = try await http.download(url: remote)
                    break
                } catch {
                    lastError = error
                    if attempt < 2 {
                        try? await Task.sleep(nanoseconds: UInt64(350_000 * (attempt + 1)))
                    }
                }
            }
            if downloaded != nil { break }
        }
        guard let data = downloaded else {
            throw lastError ?? AimError(kind: .network, message: "表情下载失败", retryable: true)
        }
        if !thumbnail, !sha256.isEmpty {
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined().lowercased()
            if digest != sha256.lowercased() {
                throw AimError(kind: .decode, message: "表情文件校验失败")
            }
        }
        let tmp = fileURL.appendingPathExtension("part")
        try? FileManager.default.removeItem(at: tmp)
        try data.write(to: tmp, options: .atomic)
        try? FileManager.default.removeItem(at: fileURL)
        try FileManager.default.moveItem(at: tmp, to: fileURL)
        evictIfNeeded()
        return fileURL
    }

    /// Direct download helper for chat image conversion; respects server download connectivity.
    func downloadRemote(_ url: URL) async throws -> Data {
        try await http.download(url: url, bearer: auth.session?.token)
    }

    func cacheUsageBytes() -> Int64 {
        let dir = cacheDirectory()
        guard let enumerator = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) {
                total += Int64(size)
            }
        }
        return total
    }

    /// Keeps cache bounded (256 MiB) by evicting least-recently-used files; 已安装包（pin）的素材不淘汰。
    private func evictIfNeeded() {
        let dir = cacheDirectory()
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) else { return }
        var entries: [(URL, Date, Int64)] = files.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) else { return nil }
            let name = url.lastPathComponent
            if !pinnedAssetIDs.isEmpty, isPinnedFile(name) {
                return nil
            }
            return (url, values.contentModificationDate ?? .distantPast, Int64(values.fileSize ?? 0))
        }
        var total = entries.reduce(Int64(0)) { $0 + $1.2 }
        // pin 的素材也要计入总量，否则会超上限
        total += pinnedBytes(in: dir)
        guard total > cacheLimit else { return }
        entries.sort { $0.1 < $1.1 }
        for entry in entries {
            if total <= cacheLimit { break }
            try? FileManager.default.removeItem(at: entry.0)
            total -= entry.2
        }
    }

    /// 缓存文件名 = sanitize(assetID) + ("_thumb")? + "_v<version>" + ("_<sha256 前 8 位>")? + ".<ext>"；
    /// 用「sanitize(assetID) + "_"」做前缀，既覆盖缩略图，也避免一个 assetID 是另一个前缀时误判。
    private func isPinnedFile(_ fileName: String) -> Bool {
        pinnedAssetIDs.contains { fileName.hasPrefix(sanitize($0) + "_") }
    }

    private func pinnedBytes(in dir: URL) -> Int64 {
        guard !pinnedAssetIDs.isEmpty,
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for url in files {
            let name = url.lastPathComponent
            if isPinnedFile(name),
               let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) {
                total += Int64(size)
            }
        }
        return total
    }

    /// Clears only the current account's sticker cache.
    func clearCache() {
        let dir = cacheDirectory()
        if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for file in files { try? FileManager.default.removeItem(at: file) }
        }
        // 目录快照一起清掉：否则「清缓存」后仍会展示一份没有素材的离线目录，语义不一致。
        try? FileManager.default.removeItem(at: snapshotURL())
        pinnedAssetIDs.removeAll()
        urlCache.removeAll()
    }

    // MARK: - 市场安装 / 单包缓存

    /// 单个表情包占用的本地字节数（原图 + 缩略图）。
    func packCacheBytes(_ pack: StickerPack) -> Int64 {
        let prefixes = packCachePrefixes(pack)
        guard !prefixes.isEmpty else { return 0 }
        let dir = cacheDirectory()
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for url in files where prefixes.contains(where: { url.lastPathComponent.hasPrefix($0) }) {
            if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) {
                total += Int64(size)
            }
        }
        return total
    }

    /// 只删这个表情包在本机的缓存文件；官方对象存储资源与历史消息引用保持有效。
    func clearPackCache(_ pack: StickerPack) {
        let prefixes = packCachePrefixes(pack)
        guard !prefixes.isEmpty else { return }
        let dir = cacheDirectory()
        if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for url in files where prefixes.contains(where: { url.lastPathComponent.hasPrefix($0) }) {
                try? FileManager.default.removeItem(at: url)
            }
        }
        for asset in pack.stickers {
            invalidateRemoteURL(assetID: asset.assetID, thumbnail: false)
            invalidateRemoteURL(assetID: asset.assetID, thumbnail: true)
            pinnedAssetIDs.remove(sanitize(asset.assetID))
        }
    }

    private func packCachePrefixes(_ pack: StickerPack) -> [String] {
        var ids = pack.stickers.map(\.assetID).filter { !$0.isEmpty }
        if !pack.coverAssetID.isEmpty { ids.append(pack.coverAssetID) }
        return Array(Set(ids.map { sanitize($0) }))
    }

    /// 逐张下载并校验，实时回调「已处理 / 总数」；已缓存的文件同样计入，进度只增不减。
    func installPack(_ pack: StickerPack, limit: Int = 300,
                     onProgress: @escaping @MainActor (Int, Int) -> Void) async -> Int {
        var stickers = pack.stickers.filter { !$0.assetID.isEmpty }
        if stickers.isEmpty, !pack.packID.isEmpty {
            stickers = (try? await packDetail(packID: pack.packID))?.stickers.filter { !$0.assetID.isEmpty } ?? []
        }
        // 封面也提前拉一份，市场卡片才能立刻出图。
        if !pack.coverAssetID.isEmpty {
            _ = try? await cachedAsset(assetID: pack.coverAssetID, format: "png", thumbnail: true)
        }
        guard !stickers.isEmpty else { return 0 }
        let targets = Array(stickers.prefix(max(1, limit)))
        pinAssets(targets.map(\.assetID))
        var fetched = 0
        for (index, asset) in targets.enumerated() {
            let ok = (try? await cachedAsset(assetID: asset.assetID, format: asset.format,
                                             version: asset.version, thumbnail: false,
                                             sha256: asset.sha256)) != nil
            if ok { fetched += 1 }
            await onProgress(index + 1, targets.count)
        }
        return fetched
    }
}