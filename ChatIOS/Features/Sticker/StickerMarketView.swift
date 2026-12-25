import SwiftUI
import UIKit

// MARK: - 安装状态（真实进度，不做假动画）

enum StickerPackInstallState: Equatable {
    case idle
    case downloading(done: Int, total: Int)
    case installed
    case failed(String)

    var progress: Double {
        if case let .downloading(done, total) = self, total > 0 {
            return Double(done) / Double(total)
        }
        return 0
    }

    var label: String {
        switch self {
        case .idle: return "安装"
        case let .downloading(done, total):
            return total > 0 ? "下载中 \(Int(Double(done) / Double(total) * 100))%" : "准备中"
        case .installed: return "已安装"
        case .failed: return "重试"
        }
    }
}

// MARK: - 市场 / 管理共用状态

@MainActor
final class StickerMarketStore: ObservableObject {
    // 市场
    @Published var packs: [StickerPack] = []
    @Published var categories: [StickerCategoryCount] = []
    @Published var total = 0
    @Published var page = 1
    @Published var hasMore = false
    @Published var loading = false
    @Published var loadingMore = false
    @Published var error: String?
    @Published var keyword = ""
    @Published var category = ""
    @Published var sort: StickerMarketSort = .recommend
    @Published var history: [String] = []
    @Published var featured: [StickerPack] = []
    @Published var hot: [StickerPack] = []
    @Published var newest: [StickerPack] = []
    @Published var installs: [String: StickerPackInstallState] = [:]

    // 管理
    @Published var installed: [StickerPack] = []
    @Published var favorites: [StickerFavoriteItem] = []
    @Published var recents: [StickerRecentItem] = []
    @Published var cacheBytes: Int64 = 0
    @Published var packBytes: [String: Int64] = [:]
    @Published var manageLoading = false
    @Published var manageError: String?
    @Published var toast: String?

    private var repo: StickerRepository?
    private var bound = false
    private let historyKey = "aim_sticker_market_history"

    init() {
        history = UserDefaults.standard.stringArray(forKey: historyKey) ?? []
    }

    func bind(_ repository: StickerRepository) {
        guard !bound else { return }
        bound = true
        repo = repository
        Task { await refreshMarket() }
    }

    // MARK: - 市场

    func refreshMarket() async {
        guard let repo else { return }
        loading = true
        error = nil
        do {
            let result = try await repo.marketPacks(category: category, keyword: keyword, sort: sort, page: 1)
            packs = result.packs
            categories = result.categoryCounts
            total = result.total
            page = result.page
            hasMore = result.hasMore
            loading = false
            markInstalledFlags()
            if category.isEmpty && keyword.isEmpty && sort == .recommend {
                await loadSections(repo)
            }
        } catch {
            loading = false
            self.error = (error as? AimError)?.message ?? error.localizedDescription
        }
    }

    private func loadSections(_ repo: StickerRepository) async {
        async let featuredPage = try? repo.marketPacks(sort: .recommend, page: 1, pageSize: 6)
        async let hotPage = try? repo.marketPacks(sort: .hot, page: 1, pageSize: 6)
        async let newestPage = try? repo.marketPacks(sort: .new, page: 1, pageSize: 6)
        let (f, h, n) = await (featuredPage, hotPage, newestPage)
        let featuredPacks = f?.packs ?? []
        featured = featuredPacks.filter(\.featured).isEmpty ? featuredPacks : featuredPacks.filter(\.featured)
        hot = h?.packs ?? []
        newest = n?.packs ?? []
    }

    func loadMore() async {
        guard let repo, !loading, !loadingMore, hasMore else { return }
        loadingMore = true
        do {
            let result = try await repo.marketPacks(category: category, keyword: keyword, sort: sort, page: page + 1)
            var merged = packs
            for pack in result.packs where !merged.contains(where: { $0.packID == pack.packID }) {
                merged.append(pack)
            }
            packs = merged
            page = result.page
            hasMore = result.hasMore
            total = result.total
            if !result.categoryCounts.isEmpty { categories = result.categoryCounts }
            markInstalledFlags()
            loadingMore = false
        } catch {
            loadingMore = false
            self.error = (error as? AimError)?.message ?? error.localizedDescription
        }
    }

    func selectCategory(_ key: String) {
        guard category != key else { return }
        category = key
        Task { await refreshMarket() }
    }

    func selectSort(_ value: StickerMarketSort) {
        guard sort != value else { return }
        sort = value
        Task { await refreshMarket() }
    }

    func search(_ text: String) {
        let kw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        keyword = kw
        if !kw.isEmpty {
            var next = history.filter { $0 != kw }
            next.insert(kw, at: 0)
            history = Array(next.prefix(10))
            UserDefaults.standard.set(history, forKey: historyKey)
        }
        Task { await refreshMarket() }
    }

    func clearSearch() {
        keyword = ""
        Task { await refreshMarket() }
    }

    func clearHistory() {
        history = []
        UserDefaults.standard.removeObject(forKey: historyKey)
    }

    private func markInstalledFlags() {
        guard let repo else { return }
        Task {
            if let list = try? await repo.installedPacks() {
                let ids = Set(list.map(\.packID))
                installed = list
                packs = packs.map { pack in
                    var copy = pack
                    copy.installed = ids.contains(pack.packID)
                    return copy
                }
                for id in ids where installs[id] == nil {
                    installs[id] = .installed
                }
            }
        }
    }

    // MARK: - 安装 / 卸载

    func install(_ packID: String, name: String) async {
        guard let repo else { return }
        if case .downloading = installs[packID] { return }
        installs[packID] = .downloading(done: 0, total: 0)
        do {
            _ = try await repo.addPack(packID: packID)
            guard let detail = try await repo.packDetail(packID: packID) else {
                throw AimError(kind: .decode, message: "服务端未返回表情包详情")
            }
            let expected = detail.stickers.filter { !$0.assetID.isEmpty }.count
            let fetched = await repo.installPack(detail) { [weak self] done, total in
                self?.installs[packID] = .downloading(done: done, total: total)
            }
            if expected > 0 && fetched == 0 {
                throw AimError(kind: .network, message: "表情资源下载失败，请检查网络后重试", retryable: true)
            }
            installs[packID] = .installed
            packs = packs.map { pack in
                var copy = pack
                if pack.packID == packID { copy.installed = true }
                return copy
            }
        } catch {
            installs[packID] = .failed((error as? AimError)?.message ?? error.localizedDescription)
        }
    }

    func uninstall(_ pack: StickerPack) async {
        guard let repo else { return }
        do {
            try await repo.removePack(packID: pack.packID)
            // 只清本地缓存；官方资源与历史消息引用保持有效。
            repo.clearPackCache(pack)
            installs[pack.packID] = .idle
            await loadManage()
        } catch {
            toast = "卸载失败：\((error as? AimError)?.message ?? error.localizedDescription)"
        }
    }

    // MARK: - 管理

    func loadManage() async {
        guard let repo else { return }
        manageLoading = true
        manageError = nil
        do {
            let list = try await repo.installedPacks()
            installed = list
            favorites = try await repo.favorites()
            recents = try await repo.recent()
            cacheBytes = repo.cacheUsageBytes()
            var bytes: [String: Int64] = [:]
            for pack in list { bytes[pack.packID] = repo.packCacheBytes(pack) }
            packBytes = bytes
            for pack in list where installs[pack.packID] == nil { installs[pack.packID] = .installed }
            manageLoading = false
        } catch {
            manageLoading = false
            manageError = (error as? AimError)?.message ?? error.localizedDescription
        }
    }

    func moveInstalled(from source: IndexSet, to destination: Int) {
        installed.move(fromOffsets: source, toOffset: destination)
        Task { await commitOrder() }
    }

    func moveInstalled(at index: Int, offset: Int) {
        let target = index + offset
        guard installed.indices.contains(index), installed.indices.contains(target) else { return }
        installed.swapAt(index, target)
        Task { await commitOrder() }
    }

    private func commitOrder() async {
        guard let repo, !installed.isEmpty else { return }
        do {
            try await repo.reorderPacks(packIDs: installed.map(\.packID))
        } catch {
            toast = "排序未保存：\((error as? AimError)?.message ?? error.localizedDescription)"
            await loadManage()
        }
    }

    func removeFavorite(_ assetID: String) async {
        guard let repo else { return }
        do {
            try await repo.removeFavorite(assetID: assetID)
            await loadManage()
        } catch {
            toast = "取消收藏失败：\((error as? AimError)?.message ?? error.localizedDescription)"
        }
    }

    func clearPackCache(_ pack: StickerPack) async {
        guard let repo else { return }
        repo.clearPackCache(pack)
        await loadManage()
    }

    func clearAllCache() async {
        guard let repo else { return }
        repo.clearCache()
        await loadManage()
    }

    // MARK: - 展示辅助

    func state(for packID: String, fallbackInstalled: Bool) -> StickerPackInstallState {
        if let state = installs[packID] { return state }
        return fallbackInstalled ? .installed : .idle
    }
}

// MARK: - 资源渲染

/// 市场/详情/管理页统一的表情图片：本地缓存优先，缺文件时按 assetID 换签名直链下载。
struct MarketStickerImage: View {
    let repo: StickerRepository
    let asset: StickerAsset
    var thumbnail = false
    var side: CGFloat = 64

    @State private var url: URL?
    @State private var failed = false

    private var animated: Bool { asset.animated && !thumbnail }
    private var isWebP: Bool { asset.format == "webp" || asset.format == "webp_animated" }

    var body: some View {
        ZStack {
            if let url {
                StickerFileView(url: url, animated: animated, isWebP: isWebP)
                    .frame(width: side, height: side)
            } else if failed {
                Button {
                    failed = false
                    Task { await load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(width: side, height: side)
            } else {
                ProgressView().frame(width: side, height: side)
            }
        }
        .task(id: "\(asset.assetID)-\(thumbnail)-\(asset.version)") { await load() }
        .accessibilityLabel(asset.altText)
    }

    private func load() async {
        do {
            let file = try await repo.cachedAsset(assetID: asset.assetID, format: asset.format,
                                                 version: asset.version, thumbnail: thumbnail,
                                                 sha256: thumbnail ? "" : asset.sha256)
            url = file
            failed = false
        } catch {
            failed = true
        }
    }
}

struct MarketPackCover: View {
    let repo: StickerRepository
    let pack: StickerPack
    var side: CGFloat = 56

    private var coverAsset: StickerAsset? {
        let id = pack.coverAssetID.isEmpty ? (pack.stickers.first?.assetID ?? "") : pack.coverAssetID
        guard !id.isEmpty else { return nil }
        return StickerAsset(assetID: id, packID: pack.packID, altText: pack.name, format: "png")
    }

    var body: some View {
        if let coverAsset {
            MarketStickerImage(repo: repo, asset: coverAsset, thumbnail: true, side: side)
        } else {
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(.secondarySystemFill))
                .frame(width: side, height: side)
        }
    }
}

// MARK: - 市场首页

struct StickerMarketView: View {
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var store = StickerMarketStore()
    @State private var searchText = ""
    @FocusState private var searchFocused: Bool

    private var filtering: Bool { !store.category.isEmpty || !store.keyword.isEmpty }
    private var showSections: Bool { !filtering && store.sort == .recommend }

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                searchBar

                if searchFocused && searchText.isEmpty && !store.history.isEmpty {
                    historyBar
                }

                sortBar
                categoryBar

                if showSections {
                    section(title: "官方精选", packs: store.featured)
                    section(title: "热门表情包", packs: store.hot)
                    section(title: "最新上架", packs: store.newest)
                    Text("全部表情包\(store.total > 0 ? "（\(store.total)）" : "")")
                        .font(.headline)
                        .padding(.horizontal, 16)
                        .padding(.top, 4)
                }

                content
            }
            .padding(.bottom, 24)
        }
        .navigationTitle("表情市场")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                NavigationLink {
                    StickerManageView()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
            }
        }
        .task { store.bind(env.stickers) }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("搜索表情包", text: $searchText)
                .focused($searchFocused)
                .submitLabel(.search)
                .onSubmit { store.search(searchText) }
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                    store.clearSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 16)
    }

    private var historyBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("搜索历史").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                Button("清除") { store.clearHistory() }.font(.caption)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(store.history, id: \.self) { word in
                        Button {
                            searchText = word
                            store.search(word)
                        } label: {
                            Text(word)
                                .font(.caption)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color(.secondarySystemFill), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 16)
    }

    private var sortBar: some View {
        HStack(spacing: 8) {
            ForEach(StickerMarketSort.allCases, id: \.self) { value in
                Button {
                    store.selectSort(value)
                } label: {
                    Text(value.label)
                        .font(.subheadline)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(store.sort == value ? Color.accentColor.opacity(0.16) : Color(.secondarySystemFill),
                                    in: Capsule())
                        .foregroundStyle(store.sort == value ? Color.accentColor : .primary)
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
    }

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                categoryChip(key: "", label: "全部")
                ForEach(store.categories) { item in
                    categoryChip(key: item.key,
                                 label: "\(stickerCategoryLabel(item.key))\(item.count > 0 ? " \(item.count)" : "")")
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func categoryChip(key: String, label: String) -> some View {
        let selected = store.category == key
        return Button {
            store.selectCategory(key)
        } label: {
            Text(label)
                .font(.subheadline)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(selected ? Color.accentColor.opacity(0.16) : Color(.secondarySystemBackground),
                            in: Capsule())
                .foregroundStyle(selected ? Color.accentColor : .secondary)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func section(title: String, packs: [StickerPack]) -> some View {
        if !packs.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline).padding(.horizontal, 16)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(packs) { pack in
                            NavigationLink {
                                StickerPackDetailView(packID: pack.packID, store: store)
                            } label: {
                                sectionCard(pack)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    private func sectionCard(_ pack: StickerPack) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            MarketPackCover(repo: env.stickers, pack: pack, side: 72)
                .frame(width: 128, height: 84)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
            Text(pack.name).font(.subheadline.weight(.medium)).lineLimit(1)
            Text("\(pack.stickerCount) 个表情").font(.caption2).foregroundStyle(.secondary)
        }
        .frame(width: 128, alignment: .leading)
    }

    @ViewBuilder
    private var content: some View {
        if store.loading {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
        } else if let error = store.error {
            VStack(spacing: 8) {
                Text(error).font(.footnote).foregroundStyle(.secondary)
                Button("重试") { Task { await store.refreshMarket() } }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
        } else if store.packs.isEmpty {
            VStack(spacing: 8) {
                Text(filtering ? "没有找到相关表情包" : "表情市场暂时没有内容").font(.footnote)
                if filtering {
                    Button("查看全部") {
                        searchText = ""
                        store.clearSearch()
                        store.selectCategory("")
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
        } else {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(store.packs) { pack in
                    NavigationLink {
                        StickerPackDetailView(packID: pack.packID, store: store)
                    } label: {
                        packCard(pack)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)

            if store.hasMore {
                Button {
                    Task { await store.loadMore() }
                } label: {
                    if store.loadingMore {
                        ProgressView()
                    } else {
                        Text("加载更多")
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
            } else {
                Text("已经到底了").font(.caption2).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity).padding(.top, 8)
            }
        }
    }

    private func packCard(_ pack: StickerPack) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            MarketPackCover(repo: env.stickers, pack: pack, side: 96)
                .frame(maxWidth: .infinity)
                .frame(height: 112)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
            Text(pack.name).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(subtitle(pack)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            if !pack.description.isEmpty {
                Text(pack.description).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
            StickerInstallControl(pack: pack, state: store.state(for: pack.packID, fallbackInstalled: pack.installed)) {
                Task { await store.install(pack.packID, name: pack.name) }
            }
        }
        .padding(10)
        .background(Color(.secondarySystemBackground).opacity(0.6), in: RoundedRectangle(cornerRadius: 18))
    }

    private func subtitle(_ pack: StickerPack) -> String {
        var parts: [String] = []
        if !pack.author.isEmpty { parts.append(pack.author) }
        if pack.stickerCount > 0 { parts.append("\(pack.stickerCount) 个") }
        if pack.downloadCount > 0 { parts.append("\(pack.downloadCount) 次下载") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - 安装按钮

struct StickerInstallControl: View {
    let pack: StickerPack
    let state: StickerPackInstallState
    let onInstall: () -> Void

    var body: some View {
        switch state {
        case .installed:
            Label("已安装", systemImage: "checkmark.circle.fill")
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.accentColor)
        case let .downloading(done, total):
            VStack(alignment: .leading, spacing: 3) {
                ProgressView(value: total > 0 ? Double(done) / Double(total) : 0)
                    .progressViewStyle(.linear)
                Text(total > 0 ? "下载中 \(done)/\(total)" : "准备中")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        case let .failed(message):
            VStack(alignment: .leading, spacing: 2) {
                Text(message).font(.caption2).foregroundStyle(.red).lineLimit(1)
                Button("重试", action: onInstall).font(.caption.weight(.medium))
            }
        case .idle:
            Button(action: onInstall) {
                Text("安装")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Color.accentColor.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }
}

// MARK: - 详情页

struct StickerPackDetailView: View {
    let packID: String
    @ObservedObject var store: StickerMarketStore
    @EnvironmentObject private var env: AppEnvironment

    @State private var pack: StickerPack?
    @State private var loading = true
    @State private var error: String?
    @State private var preview: StickerAsset?
    @State private var showShare = false

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)

    var body: some View {
        Group {
            if loading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error {
                VStack(spacing: 10) {
                    Text(error).font(.footnote).foregroundStyle(.secondary)
                    Button("重试") { Task { await load() } }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let pack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        header(pack)
                        StickerInstallControl(pack: pack,
                                              state: store.state(for: pack.packID, fallbackInstalled: pack.installed)) {
                            Task { await store.install(pack.packID, name: pack.name) }
                        }
                        .padding(.horizontal, 16)

                        Text("表情预览（\(pack.stickers.count) 个）")
                            .font(.headline)
                            .padding(.horizontal, 16)

                        LazyVGrid(columns: columns, spacing: 10) {
                            ForEach(pack.stickers) { asset in
                                Button {
                                    preview = asset
                                } label: {
                                    MarketStickerImage(repo: env.stickers, asset: asset, thumbnail: false, side: 76)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 92)
                                        .background(Color(.secondarySystemBackground).opacity(0.7),
                                                    in: RoundedRectangle(cornerRadius: 14))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)

                        if !pack.license.isEmpty || !pack.attribution.isEmpty {
                            Text("来源与授权：\(pack.license.isEmpty ? "未标注" : pack.license)\(pack.attribution.isEmpty ? "" : " · \(pack.attribution)")")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 16)
                        }
                    }
                    .padding(.vertical, 12)
                }
            }
        }
        .navigationTitle(pack?.name ?? "表情包")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    showShare = true
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .disabled(pack == nil)
            }
        }
        .sheet(isPresented: $showShare) {
            if let pack {
                let text = "我在 AIM 发现表情包「\(pack.name)」\(pack.author.isEmpty ? "" : "（作者：\(pack.author)）")，\(pack.stickerCount) 个表情。"
                ActivityShareSheet(items: [text])
            }
        }
        .sheet(item: $preview) { asset in
            VStack(spacing: 10) {
                MarketStickerImage(repo: env.stickers, asset: asset, thumbnail: false, side: 220)
                Text("\(asset.altText) · \(asset.format)\(asset.animated ? " · 动图" : "")")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("关闭") { preview = nil }.padding(.top, 4)
            }
            .padding(24)
            .presentationDetents([.medium, .large])
        }
        .task { await load() }
    }

    private func header(_ pack: StickerPack) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                MarketPackCover(repo: env.stickers, pack: pack, side: 84)
                    .frame(width: 96, height: 96)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20))
                VStack(alignment: .leading, spacing: 4) {
                    Text(pack.name).font(.title3.weight(.semibold))
                    if !pack.author.isEmpty {
                        Text("作者：\(pack.author)").font(.caption).foregroundStyle(.secondary)
                    }
                    Text(metaLine(pack)).font(.caption).foregroundStyle(.secondary)
                    if pack.downloadCount > 0 {
                        Text("下载 \(pack.downloadCount) 次").font(.caption2).foregroundStyle(.tertiary)
                    }
                }
                Spacer(minLength: 0)
            }
            if !pack.description.isEmpty {
                Text(pack.description).font(.subheadline)
            }
        }
        .padding(.horizontal, 16)
    }

    private func metaLine(_ pack: StickerPack) -> String {
        var parts: [String] = []
        if pack.stickerCount > 0 { parts.append("\(pack.stickerCount) 个表情") }
        if pack.downloadSize > 0 { parts.append(byteText(pack.downloadSize)) }
        parts.append("v\(pack.version)")
        if !pack.updatedAt.isEmpty { parts.append("更新于 \(pack.updatedAt.prefix(10))") }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        loading = true
        do {
            pack = try await env.stickers.packDetail(packID: packID)
            error = pack == nil ? "表情包不存在或已下架" : nil
            loading = false
        } catch {
            self.error = (error as? AimError)?.message ?? error.localizedDescription
            loading = false
        }
    }
}

// MARK: - 管理页

struct StickerManageView: View {
    @StateObject private var store = StickerMarketStore()
    @EnvironmentObject private var env: AppEnvironment
    @State private var tab = 0
    @State private var pendingUninstall: StickerPack?
    @State private var showCacheAll = false

    var body: some View {
        VStack(spacing: 0) {
            cacheCard
            Picker("", selection: $tab) {
                Text("已安装 \(store.installed.count)").tag(0)
                Text("收藏 \(store.favorites.count)").tag(1)
                Text("最近使用 \(store.recents.count)").tag(2)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)

            if store.manageLoading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error = store.manageError {
                VStack(spacing: 8) {
                    Text(error).font(.footnote).foregroundStyle(.secondary)
                    Button("重试") { Task { await store.loadManage() } }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                switch tab {
                case 0: installedList
                case 1: favoritesList
                default: recentList
                }
            }
        }
        .navigationTitle("表情管理")
        .navigationBarTitleDisplayMode(.inline)
        .task { store.bind(env.stickers); await store.loadManage() }
        .alert("卸载「\(pendingUninstall?.name ?? "")」？",
               isPresented: Binding(get: { pendingUninstall != nil }, set: { if !$0 { pendingUninstall = nil } })) {
            Button("取消", role: .cancel) { pendingUninstall = nil }
            Button("卸载", role: .destructive) {
                if let pack = pendingUninstall {
                    Task { await store.uninstall(pack) }
                }
                pendingUninstall = nil
            }
        } message: {
            Text("会移除安装关系并清理本地缓存；历史消息里的表情仍可正常显示。")
        }
        .alert("已清理表情缓存", isPresented: $showCacheAll) {
            Button("好", role: .cancel) {}
        }
    }

    private var cacheCard: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("表情缓存").font(.caption).foregroundStyle(.secondary)
                Text(byteText(store.cacheBytes)).font(.headline)
            }
            Spacer()
            Button("清理全部") {
                Task {
                    await store.clearAllCache()
                    showCacheAll = true
                }
            }
            .font(.subheadline)
        }
        .padding(14)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
        .padding(16)
    }

    private var installedList: some View {
        List {
            ForEach(Array(store.installed.enumerated()), id: \.element.packID) { index, pack in
                HStack(spacing: 10) {
                    MarketPackCover(repo: env.stickers, pack: pack, side: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pack.name).font(.subheadline.weight(.medium)).lineLimit(1)
                        Text(detailLine(pack)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Menu {
                        Button("上移") { store.moveInstalled(at: index, offset: -1) }
                        Button("下移") { store.moveInstalled(at: index, offset: 1) }
                        Button("清理缓存") { Task { await store.clearPackCache(pack) } }
                        Button("卸载", role: .destructive) { pendingUninstall = pack }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.title3)
                    }
                }
            }
            .onMove { source, destination in
                store.moveInstalled(from: source, to: destination)
            }
        }
        .listStyle(.plain)
        .environment(\.editMode, .constant(.active))
    }

    private func detailLine(_ pack: StickerPack) -> String {
        var parts: [String] = ["\(pack.stickerCount) 个"]
        if !pack.installedAt.isEmpty { parts.append("安装于 \(pack.installedAt.prefix(10))") }
        let bytes = store.packBytes[pack.packID] ?? 0
        if bytes > 0 { parts.append(byteText(bytes)) }
        return parts.joined(separator: " · ")
    }

    private var favoritesList: some View {
        Group {
            if store.favorites.isEmpty {
                emptyHint("还没有收藏的表情", "在表情包详情里长按表情即可收藏")
            } else {
                List {
                    ForEach(store.favorites) { item in
                        HStack(spacing: 10) {
                            MarketStickerImage(repo: env.stickers, asset: item.asset, thumbnail: false, side: 48)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.asset.altText).font(.subheadline).lineLimit(1)
                                Text("\(item.asset.format)\(item.asset.animated ? " · 动图" : "")")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("取消收藏") {
                                Task { await store.removeFavorite(item.asset.assetID) }
                            }
                            .font(.caption)
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    private var recentList: some View {
        Group {
            if store.recents.isEmpty {
                emptyHint("还没有使用记录", "在聊天里发送表情后会出现在这里")
            } else {
                List {
                    ForEach(store.recents) { item in
                        HStack(spacing: 10) {
                            MarketStickerImage(repo: env.stickers, asset: item.asset, thumbnail: false, side: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.asset.altText).font(.subheadline).lineLimit(1)
                                Text("使用 \(item.useCount) 次 · \(item.usedAt.prefix(19))")
                                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    private func emptyHint(_ title: String, _ subtitle: String) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.subheadline)
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - 工具

func stickerCategoryLabel(_ key: String) -> String {
    switch key {
    case "": return "全部"
    case "animals": return "动物"
    case "daily": return "日常"
    case "festival": return "节日"
    case "mood": return "心情"
    case "work": return "工作"
    case "funny": return "搞笑"
    case "cute": return "可爱"
    case "text": return "文字"
    case "anime": return "动漫"
    default: return key
    }
}

func byteText(_ bytes: Int64) -> String {
    if bytes <= 0 { return "0 B" }
    let kb = Double(bytes) / 1024
    if kb < 1024 { return String(format: "%.0f KB", kb) }
    return String(format: "%.1f MB", kb / 1024)
}

/// 系统分享面板（表情包文本分享）。
struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}