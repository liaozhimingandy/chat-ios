import SwiftUI
import UIKit
import WebKit

// MARK: - Image rendering (PNG / WebP / GIF / animated WebP)

/// Renders cached sticker files with platform components: UIImageView animates GIF,
/// WKWebView renders animated WebP, static files use UIImage. Offscreen rows are
/// dismantled by LazyVStack so animations stop when scrolled away.
struct StickerFileView: UIViewRepresentable {
    let url: URL
    let animated: Bool
    let isWebP: Bool

    func makeUIView(context: Context) -> UIView {
        if animated && isWebP {
            let web = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
            web.isOpaque = false
            web.backgroundColor = .clear
            web.scrollView.isScrollEnabled = false
            web.scrollView.backgroundColor = .clear
            web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
            return web
        }
        let iv = UIImageView()
        iv.contentMode = .scaleAspectFit
        iv.backgroundColor = .clear
        if let image = UIImage(contentsOfFile: url.path) {
            iv.image = image
            if animated, let frames = image.images, !frames.isEmpty {
                iv.animationImages = frames
                iv.animationDuration = image.duration > 0 ? image.duration : 1.0
                iv.animationRepeatCount = 0
                iv.startAnimating()
            }
        }
        return iv
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        if let web = uiView as? WKWebView {
            if web.url != url { web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent()) }
            return
        }
        guard let iv = uiView as? UIImageView else { return }
        if iv.accessibilityIdentifier != url.path {
            iv.accessibilityIdentifier = url.path
            iv.image = UIImage(contentsOfFile: url.path)
            if animated, let image = iv.image, let frames = image.images, !frames.isEmpty {
                iv.animationImages = frames
                iv.animationDuration = image.duration > 0 ? image.duration : 1.0
                iv.animationRepeatCount = 0
                iv.startAnimating()
            }
        }
    }
}

struct StickerThumbnailView: View {
    @ObservedObject var model: ChatViewModel
    let asset: StickerAsset
    var thumbnail: Bool = true
    var side: CGFloat = 72

    private var useThumb: Bool { thumbnail && (asset.animated || !asset.thumbnail.isEmpty) }
    private var key: String { model.stickerCacheKey(asset, thumbnail: useThumb) }
    private var localURL: URL? {
        if let url = model.stickerPaths[key], FileManager.default.fileExists(atPath: url.path) { return url }
        return nil
    }

    var body: some View {
        ZStack {
            if let url = localURL {
                let animated = asset.animated && !useThumb
                StickerFileView(url: url,
                                animated: animated,
                                isWebP: asset.format == "webp_animated" || asset.format == "webp")
                    .frame(width: side, height: side)
            } else if model.stickerFailed.contains(key) {
                VStack(spacing: 3) {
                    Text("[表情]").font(.caption2).foregroundStyle(.secondary)
                    Button("重试") {
                        Task { await model.ensureStickerCached(asset, thumbnail: thumbnail, forceRefresh: true) }
                    }
                    .font(.caption2)
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                }
                .frame(width: side, height: side)
            } else {
                ProgressView().frame(width: side, height: side)
            }
        }
        .task(id: key) {
            await model.ensureStickerCached(asset, thumbnail: thumbnail)
        }
        .accessibilityLabel(asset.altText)
    }
}

/// Chat bubble sticker renderer: stable assetID path first, legacy URL fallback second,
/// text placeholder last. Never blocks text messaging when sticker download fails.
struct StickerBubbleView: View {
    @ObservedObject var model: ChatViewModel
    /// 表情消息体。**不能叫 `body`**：SwiftUI 的 `var body: some View` 已占用该名字。
    let sticker: StickerBody

    var body: some View {
        if sticker.hasStableAsset {
            let asset = StickerAsset(
                assetID: sticker.assetID,
                packID: sticker.packID,
                stickerID: sticker.stickerID,
                altText: sticker.altText,
                format: sticker.format,
                version: sticker.version,
                thumbnail: sticker.thumbnail
            )
            ZStack {
                if let url = model.stickerPaths[model.stickerCacheKey(asset, thumbnail: false)],
                   FileManager.default.fileExists(atPath: url.path) {
                    StickerFileView(url: url, animated: asset.animated,
                                    isWebP: asset.format == "webp_animated" || asset.format == "webp")
                        .frame(width: 128, height: 128)
                } else if model.stickerFailed.contains(model.stickerCacheKey(asset, thumbnail: false)) {
                    fallback
                } else {
                    ProgressView().frame(width: 96, height: 96)
                }
            }
            .task(id: "\(model.stickerCacheKey(asset, thumbnail: false))|\(sticker.assetID)") {
                await model.ensureStickerCached(asset, thumbnail: false)
            }
        } else {
            fallback
        }
    }

    @ViewBuilder
    private var fallback: some View {
        if let url = AimMediaUrl.url(sticker.url), !sticker.url.isEmpty {
            AimAsyncImage(url: url) { phase in
                switch phase {
                case .success(let image): image.resizable().scaledToFit()
                case .failure: placeholder
                default: ProgressView().frame(width: 72, height: 72)
                }
            }
            .frame(maxWidth: 132, maxHeight: 132)
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        Text("[表情] \(sticker.altText)")
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Sticker panel

struct StickerPanelView: View {
    @ObservedObject var model: ChatViewModel

    private let tabs: [(String, String)] = [
        ("emoji", "Emoji"), ("recent", "最近"), ("favorite", "收藏"), ("mine", "我的"), ("add", "添加"),
    ]
    private let emojis: [String] = [
        "😀", "😁", "😂", "🤣", "😊", "😇", "🙂", "😉",
        "😍", "🥰", "😘", "😋", "😜", "🤪", "🤔", "🤨",
        "😐", "😑", "🙄", "😏", "😒", "😔", "😢", "😭",
        "😤", "😡", "🤯", "😱", "😳", "🥵", "🥶", "😴",
        "🤤", "😷", "🤒", "🤗", "🤭", "🧐", "😎", "🤓",
        "🥳", "😺", "🙏", "👍", "👎", "👌", "👏", "🙌",
        "💪", "❤️",
    ]
    private let assetColumns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)
    private let emojiColumns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 8)

    @State private var detailPack: StickerPack?
    @State private var showMarket = false
    @State private var showManage = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(tabs, id: \.0) { tab, label in
                            Button {
                                model.selectStickerTab(tab)
                            } label: {
                                Text(label)
                                    .font(.caption.weight(model.stickerTab == tab ? .semibold : .regular))
                                    .foregroundStyle(model.stickerTab == tab ? Color.accentColor : Color.secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        model.stickerTab == tab ? Color.accentColor.opacity(0.12) : Color.clear,
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                }
                if model.stickerLoading { ProgressView().scaleEffect(0.7) }
                Button {
                    showMarket = true
                } label: { Image(systemName: "bag").font(.caption) }
                Button {
                    showManage = true
                } label: { Image(systemName: "slider.horizontal.3").font(.caption) }
                Button {
                    Task { await model.refreshStickerUserState() }
                } label: { Image(systemName: "arrow.clockwise").font(.caption) }
                .padding(.trailing, 2)
                Button {
                    Task { await model.clearStickerCache() }
                } label: { Image(systemName: "trash").font(.caption) }
                .padding(.trailing, 8)
            }
            .padding(.vertical, 6)
            Divider()
            if let err = model.stickerError {
                Text(err).font(.caption2).foregroundStyle(.red).lineLimit(1).padding(.horizontal, 10).padding(.top, 4)
            }
            tabContent()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(.secondarySystemBackground))
        .sheet(item: $detailPack) { pack in
            StickerPackDetailSheet(pack: pack, model: model)
        }
        .sheet(isPresented: $showMarket) {
            NavigationStack {
                StickerMarketView()
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("关闭") { showMarket = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showManage) {
            NavigationStack {
                StickerManageView()
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("关闭") { showManage = false }
                        }
                    }
            }
        }
        .sheet(item: Binding(
            get: { model.stickerPreview },
            set: { model.previewSticker($0) }
        )) { asset in
            StickerPreviewSheet(asset: asset, model: model)
        }
    }

    @ViewBuilder
    private func tabContent() -> some View {
        switch model.stickerTab {
        case "emoji": emojiTab
        case "recent": assetGrid(model.stickerRecents, empty: "还没有最近使用的表情")
        case "favorite": assetGrid(model.stickerFavorites, empty: "还没有收藏表情，长按聊天图片即可收藏")
        case "mine": mineTab
        case "add": discoverTab
        default: emojiTab
        }
    }

    private var emojiTab: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVGrid(columns: emojiColumns, spacing: 8) {
                    ForEach(emojis, id: \.self) { emoji in
                        Button {
                            model.draftText += emoji
                        } label: {
                            Text(emoji).font(.system(size: 26)).frame(maxWidth: .infinity, minHeight: 34)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(10)
            }
            if !model.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    Task { await model.sendText() }
                } label: {
                    Text("发送当前文本").font(.footnote.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            }
        }
    }

    @ViewBuilder
    private func assetGrid(_ assets: [StickerAsset], empty: String) -> some View {
        if assets.isEmpty {
            emptyHint(empty)
        } else {
            ScrollView {
                LazyVGrid(columns: assetColumns, spacing: 10) {
                    ForEach(assets) { asset in
                        stickerCell(asset)
                    }
                }
                .padding(10)
            }
        }
    }

    private func emptyHint(_ text: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "face.smiling").font(.title2).foregroundStyle(.secondary)
            Text(text).font(.caption).foregroundStyle(.secondary)
        }
        .padding(20)
    }

    private func stickerCell(_ asset: StickerAsset) -> some View {
        ZStack(alignment: .topTrailing) {
            StickerThumbnailView(model: model, asset: asset, thumbnail: true, side: 68)
                .frame(maxWidth: .infinity, minHeight: 72)
                .contentShape(Rectangle())
                .onTapGesture {
                    if model.isSelecting { return }
                    Task { await model.sendSticker(asset) }
                }
                .onLongPressGesture(minimumDuration: 0.4) {
                    model.previewSticker(asset)
                }
            if model.stickerSending.contains(asset.assetID) {
                ProgressView().scaleEffect(0.7).padding(2)
            } else {
                Button {
                    Task { await model.toggleStickerFavorite(asset) }
                } label: {
                    Image(systemName: model.isStickerFavorite(asset.assetID) ? "star.fill" : "star")
                        .font(.caption2)
                        .foregroundStyle(model.isStickerFavorite(asset.assetID) ? Color.orange : Color.secondary)
                        .padding(3)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var mineTab: some View {
        VStack(spacing: 0) {
            if model.installedStickerPacks.isEmpty {
                emptyHint("还没有添加表情包，去「添加」里发现官方表情")
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(model.installedStickerPacks) { pack in
                            Button {
                                model.selectStickerPack(pack.packID)
                            } label: {
                                Text(pack.name)
                                    .font(.caption.weight(model.stickerActivePackID == pack.packID ? .semibold : .regular))
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(
                                        model.stickerActivePackID == pack.packID ? Color.accentColor.opacity(0.16) : Color.clear,
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
                if let pack = model.installedStickerPacks.first(where: { $0.packID == model.stickerActivePackID }) {
                    VStack(spacing: 2) {
                        Text("\(pack.name) · v\(pack.version) · \(pack.stickers.count) 张 · \(pack.license)")
                            .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        HStack(spacing: 12) {
                            Button("前移") { Task { await model.moveStickerPack(pack.packID, delta: -1) } }
                            Button("后移") { Task { await model.moveStickerPack(pack.packID, delta: 1) } }
                            Button("移除", role: .destructive) { Task { await model.removeStickerPack(pack) } }
                        }
                        .font(.caption2)
                    }
                    .padding(.bottom, 4)
                    assetGrid(pack.stickers, empty: "该表情包暂无表情")
                }
            }
        }
    }

    private var discoverTab: some View {
        VStack(spacing: 0) {
            if model.stickerCatalog.isEmpty && !model.stickerLoading {
                emptyHint("暂时无法获取官方表情包，请检查网络后重试")
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(model.stickerCatalog) { pack in
                            HStack(spacing: 10) {
                                if let cover = pack.stickers.first(where: { $0.assetID == pack.coverAssetID }) ?? pack.stickers.first {
                                    StickerThumbnailView(model: model, asset: cover, thumbnail: true, side: 56)
                                } else {
                                    Image(systemName: "face.smiling.inverse").font(.title2).frame(width: 56, height: 56)
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(pack.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    Text(pack.description).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                                    Text("\(pack.author) · \(pack.stickerCount) 张 · \(pack.license) · \(byteText(pack.downloadSize))")
                                        .font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                VStack(spacing: 4) {
                                    Button("详情") { detailPack = pack }
                                        .font(.caption2).buttonStyle(.bordered)
                                    if pack.installed {
                                        Button("移除", role: .destructive) { Task { await model.removeStickerPack(pack) } }
                                            .font(.caption2).buttonStyle(.bordered)
                                    } else {
                                        Button("添加") { Task { await model.addStickerPack(pack) } }
                                            .font(.caption2).buttonStyle(.borderedProminent)
                                    }
                                }
                            }
                            .padding(10)
                            .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                    .padding(10)
                }
            }
        }
    }

    private func byteText(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 KB" }
        let kb = Double(bytes) / 1024.0
        if kb < 1024 { return String(format: "%.0f KB", kb) }
        return String(format: "%.1f MB", kb / 1024.0)
    }
}

struct StickerPreviewSheet: View {
    let asset: StickerAsset
    @ObservedObject var model: ChatViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 18) {
            StickerThumbnailView(model: model, asset: asset, thumbnail: false, side: 220)
            Text(asset.altText).font(.footnote).foregroundStyle(.secondary)
            HStack(spacing: 14) {
                Button {
                    Task { await model.toggleStickerFavorite(asset) }
                } label: {
                    Label(model.isStickerFavorite(asset.assetID) ? "取消收藏" : "收藏",
                          systemImage: model.isStickerFavorite(asset.assetID) ? "star.fill" : "star")
                        .frame(minWidth: 110)
                }
                .buttonStyle(.bordered)
                Button {
                    Task { await model.sendSticker(asset) }
                    dismiss()
                } label: {
                    Label("发送", systemImage: "arrow.up.circle.fill").frame(minWidth: 110)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .presentationDetents([.medium])
    }
}

struct StickerPackDetailSheet: View {
    let pack: StickerPack
    @ObservedObject var model: ChatViewModel
    @Environment(\.dismiss) private var dismiss
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(pack.name).font(.title3.weight(.semibold))
                    Text(pack.description).font(.footnote).foregroundStyle(.secondary)
                    Group {
                        detailRow("作者/来源", pack.author)
                        detailRow("版本", "v\(pack.version)")
                        detailRow("表情数量", "\(pack.stickerCount)")
                        detailRow("授权类型", pack.license)
                        detailRow("授权说明", pack.attribution.isEmpty ? pack.licenseNotes : pack.attribution)
                        detailRow("商业使用", pack.commercialUse ? "允许" : "不允许")
                        detailRow("允许修改", pack.modificationAllowed ? "允许" : "不允许")
                        detailRow("允许再分发", pack.redistributionAllowed ? "允许" : "不允许")
                        detailRow("下载大小", "\(pack.downloadSize) bytes")
                        detailRow("创建时间", pack.createdAt)
                        detailRow("更新时间", pack.updatedAt)
                    }
                    .font(.caption)
                    HStack {
                        if pack.installed {
                            Button("移除表情包", role: .destructive) {
                                Task { await model.removeStickerPack(pack); dismiss() }
                            }
                        } else {
                            Button("添加表情包") {
                                Task { await model.addStickerPack(pack); dismiss() }
                            }
                        }
                    }
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(pack.stickers) { asset in
                            StickerThumbnailView(model: model, asset: asset, thumbnail: true, side: 64)
                                .frame(minHeight: 68)
                                .onTapGesture { Task { await model.sendSticker(asset) } }
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle("表情包详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
        }
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label).foregroundStyle(.secondary).frame(width: 78, alignment: .leading)
            Text(value.isEmpty ? "-" : value).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}