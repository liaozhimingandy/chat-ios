import Foundation

/// Structured sticker payload shared with SDK Core / Server / Android.
/// Stored as JSON inside CustomElem.Data with Extension == "sticker".
struct StickerPayload: Codable, Equatable, Sendable {
    var customType: String = "sticker"
    var schema: Int = 1
    var packID: String = ""
    var stickerID: String = ""
    var assetID: String = ""
    var format: String = "png"
    var thumbnail: String = ""
    var altText: String = "表情"
    var version: Int = 1
    /// Legacy compatibility only. New messages must keep this empty.
    var url: String = ""

    init(packID: String = "", stickerID: String = "", assetID: String = "",
         format: String = "png", thumbnail: String = "", altText: String = "表情",
         version: Int = 1, url: String = "") {
        self.packID = packID
        self.stickerID = stickerID
        self.assetID = assetID
        self.format = format.isEmpty ? "png" : format
        self.thumbnail = thumbnail
        self.altText = altText.isEmpty ? "表情" : altText
        self.version = max(0, version)
        self.url = url
    }

    var animated: Bool { format == "gif" || format == "webp_animated" }
}

/// Normalized sticker view used by chat bubbles and the panel.
struct StickerBody: Equatable, Sendable {
    var packID: String = ""
    var stickerID: String = ""
    var assetID: String = ""
    var format: String = "png"
    var thumbnail: String = ""
    var altText: String = "表情"
    var version: Int = 1
    var url: String = ""

    var hasStableAsset: Bool { !assetID.isEmpty }
    var animated: Bool { format == "gif" || format == "webp_animated" }
}

struct StickerAsset: Codable, Equatable, Identifiable, Sendable {
    var assetID: String
    var packID: String = ""
    var stickerID: String = ""
    var altText: String = "表情"
    var format: String = "png"
    var width: Int = 0
    var height: Int = 0
    var frameCount: Int = 1
    var durationMs: Int64 = 0
    var animatedFlag: Bool = false
    var version: Int = 1
    var size: Int64 = 0
    var sha256: String = ""
    var thumbnail: String = ""
    var source: String = "official"

    var id: String { assetID }
    var animated: Bool { animatedFlag || format == "gif" || format == "webp_animated" }
    var isCustom: Bool { source == "custom" }

    enum CodingKeys: String, CodingKey {
        case assetID, packID, stickerID, altText, format, width, height, frameCount, durationMs, animated, version, size, sha256, thumbnail, source
    }

    init(assetID: String, packID: String = "", stickerID: String = "", altText: String = "表情",
         format: String = "png", width: Int = 0, height: Int = 0, frameCount: Int = 1,
         durationMs: Int64 = 0, animatedFlag: Bool = false, version: Int = 1, size: Int64 = 0,
         sha256: String = "", thumbnail: String = "", source: String = "official") {
        self.assetID = assetID
        self.packID = packID
        self.stickerID = stickerID
        self.altText = altText.isEmpty ? "表情" : altText
        self.format = format.isEmpty ? "png" : format
        self.width = width
        self.height = height
        self.frameCount = frameCount
        self.durationMs = durationMs
        self.animatedFlag = animatedFlag
        self.version = version
        self.size = size
        self.sha256 = sha256
        self.thumbnail = thumbnail
        self.source = source.isEmpty ? "official" : source
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        assetID = (try? c.decode(String.self, forKey: .assetID)) ?? ""
        packID = (try? c.decode(String.self, forKey: .packID)) ?? ""
        stickerID = (try? c.decode(String.self, forKey: .stickerID)) ?? ""
        altText = ((try? c.decode(String.self, forKey: .altText)) ?? "").isEmpty ? "表情" : ((try? c.decode(String.self, forKey: .altText)) ?? "表情")
        let f = (try? c.decode(String.self, forKey: .format)) ?? "png"
        format = f.isEmpty ? "png" : f
        width = (try? c.decode(Int.self, forKey: .width)) ?? 0
        height = (try? c.decode(Int.self, forKey: .height)) ?? 0
        frameCount = (try? c.decode(Int.self, forKey: .frameCount)) ?? 1
        durationMs = (try? c.decode(Int64.self, forKey: .durationMs)) ?? 0
        animatedFlag = (try? c.decode(Bool.self, forKey: .animated)) ?? false
        version = (try? c.decode(Int.self, forKey: .version)) ?? 1
        size = (try? c.decode(Int64.self, forKey: .size)) ?? 0
        sha256 = (try? c.decode(String.self, forKey: .sha256)) ?? ""
        thumbnail = (try? c.decode(String.self, forKey: .thumbnail)) ?? ""
        let src = (try? c.decode(String.self, forKey: .source)) ?? ""
        source = src.isEmpty ? "official" : src
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(assetID, forKey: .assetID)
        try c.encode(packID, forKey: .packID)
        try c.encode(stickerID, forKey: .stickerID)
        try c.encode(altText, forKey: .altText)
        try c.encode(format, forKey: .format)
        try c.encode(width, forKey: .width)
        try c.encode(height, forKey: .height)
        try c.encode(frameCount, forKey: .frameCount)
        try c.encode(durationMs, forKey: .durationMs)
        try c.encode(animatedFlag, forKey: .animated)
        try c.encode(version, forKey: .version)
        try c.encode(size, forKey: .size)
        try c.encode(sha256, forKey: .sha256)
        try c.encode(thumbnail, forKey: .thumbnail)
        try c.encode(source, forKey: .source)
    }
}

struct StickerPack: Codable, Equatable, Identifiable, Sendable {
    var packID: String
    var name: String
    var description: String = ""
    var category: String = ""
    var coverAssetID: String = ""
    var version: Int = 1
    var author: String = ""
    var sourceURL: String = ""
    var license: String = ""
    var attribution: String = ""
    var licenseNotes: String = ""
    var commercialUse: Bool = false
    var modificationAllowed: Bool = false
    var redistributionAllowed: Bool = false
    var downloadSize: Int64 = 0
    var stickerCount: Int = 0
    var createdAt: String = ""
    var updatedAt: String = ""
    var installed: Bool = false
    var sortOrder: Int = 0
    /// 市场运营字段：官方精选（服务端 im_sticker_pack.featured）。
    var featured: Bool = false
    /// 真实下载量（服务端首次安装时累加）。
    var downloadCount: Int64 = 0
    /// 本用户安装时间（ISO8601，未安装为空）。
    var installedAt: String = ""
    var stickers: [StickerAsset] = []

    var id: String { packID }

    enum CodingKeys: String, CodingKey {
        case packID, name, description, category, coverAssetID, version, author, sourceURL, license, attribution,
             licenseNotes, commercialUse, modificationAllowed, redistributionAllowed, downloadSize, stickerCount,
             createdAt, updatedAt, installed, sortOrder, featured, downloadCount, installedAt, stickers
    }

    init(packID: String, name: String = "", description: String = "", category: String = "",
         coverAssetID: String = "", version: Int = 1, author: String = "", sourceURL: String = "",
         license: String = "", attribution: String = "", licenseNotes: String = "",
         commercialUse: Bool = false, modificationAllowed: Bool = false, redistributionAllowed: Bool = false,
         downloadSize: Int64 = 0, stickerCount: Int = 0, createdAt: String = "", updatedAt: String = "",
         installed: Bool = false, sortOrder: Int = 0, featured: Bool = false, downloadCount: Int64 = 0,
         installedAt: String = "", stickers: [StickerAsset] = []) {
        self.packID = packID
        self.name = name.isEmpty ? packID : name
        self.description = description
        self.category = category
        self.coverAssetID = coverAssetID
        self.version = version
        self.author = author
        self.sourceURL = sourceURL
        self.license = license
        self.attribution = attribution
        self.licenseNotes = licenseNotes
        self.commercialUse = commercialUse
        self.modificationAllowed = modificationAllowed
        self.redistributionAllowed = redistributionAllowed
        self.downloadSize = downloadSize
        self.stickerCount = stickerCount
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.installed = installed
        self.sortOrder = sortOrder
        self.stickers = stickers
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        packID = (try? c.decode(String.self, forKey: .packID)) ?? ""
        let n = (try? c.decode(String.self, forKey: .name)) ?? ""
        name = n.isEmpty ? packID : n
        description = (try? c.decode(String.self, forKey: .description)) ?? ""
        category = (try? c.decode(String.self, forKey: .category)) ?? ""
        coverAssetID = (try? c.decode(String.self, forKey: .coverAssetID)) ?? ""
        version = (try? c.decode(Int.self, forKey: .version)) ?? 1
        author = (try? c.decode(String.self, forKey: .author)) ?? ""
        sourceURL = (try? c.decode(String.self, forKey: .sourceURL)) ?? ""
        license = (try? c.decode(String.self, forKey: .license)) ?? ""
        attribution = (try? c.decode(String.self, forKey: .attribution)) ?? ""
        licenseNotes = (try? c.decode(String.self, forKey: .licenseNotes)) ?? ""
        commercialUse = (try? c.decode(Bool.self, forKey: .commercialUse)) ?? false
        modificationAllowed = (try? c.decode(Bool.self, forKey: .modificationAllowed)) ?? false
        redistributionAllowed = (try? c.decode(Bool.self, forKey: .redistributionAllowed)) ?? false
        downloadSize = (try? c.decode(Int64.self, forKey: .downloadSize)) ?? 0
        stickerCount = (try? c.decode(Int.self, forKey: .stickerCount)) ?? 0
        createdAt = (try? c.decode(String.self, forKey: .createdAt)) ?? ""
        updatedAt = (try? c.decode(String.self, forKey: .updatedAt)) ?? ""
        installed = (try? c.decode(Bool.self, forKey: .installed)) ?? false
        sortOrder = (try? c.decode(Int.self, forKey: .sortOrder)) ?? 0
        featured = (try? c.decode(Bool.self, forKey: .featured)) ?? false
        downloadCount = (try? c.decode(Int64.self, forKey: .downloadCount)) ?? 0
        installedAt = (try? c.decode(String.self, forKey: .installedAt)) ?? ""
        stickers = (try? c.decode([StickerAsset].self, forKey: .stickers)) ?? []
    }
}

/// 市场分类（key + 该分类下表情包数量，来自服务端真实统计）。
struct StickerCategoryCount: Equatable, Sendable, Identifiable {
    var key: String
    var count: Int
    var id: String { key }
}

/// 市场排序：与服务端 `sort` 参数一一对应。
enum StickerMarketSort: String, CaseIterable, Sendable {
    case recommend
    case hot
    case new

    var label: String {
        switch self {
        case .recommend: return "推荐"
        case .hot: return "热门"
        case .new: return "最新"
        }
    }
}

/// 一页市场数据（服务端分页 + 分类统计）。
struct StickerMarketPage: Equatable, Sendable {
    var packs: [StickerPack] = []
    var categories: [String] = []
    var categoryCounts: [StickerCategoryCount] = []
    var total: Int = 0
    var page: Int = 1
    var pageSize: Int = 20
    var hasMore: Bool = false
}

struct StickerCatalog: Equatable, Sendable {
    var packs: [StickerPack]
    var categories: [String]
}

struct StickerFavoriteItem: Equatable, Sendable, Identifiable {
    var asset: StickerAsset
    var createdAt: String = ""
    var id: String { asset.assetID }

    init?(json: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: json),
              let asset = try? JSONDecoder().decode(StickerAsset.self, from: data),
              !asset.assetID.isEmpty else { return nil }
        self.asset = asset
        self.createdAt = (json["createdAt"] as? String) ?? ""
    }
}

struct StickerRecentItem: Equatable, Sendable, Identifiable {
    var asset: StickerAsset
    var usedAt: String = ""
    var useCount: Int = 1
    var id: String { asset.assetID }

    init?(json: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: json),
              let asset = try? JSONDecoder().decode(StickerAsset.self, from: data),
              !asset.assetID.isEmpty else { return nil }
        self.asset = asset
        self.usedAt = (json["usedAt"] as? String) ?? ""
        self.useCount = (json["useCount"] as? Int) ?? 1
    }
}