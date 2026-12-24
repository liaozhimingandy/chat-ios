import SwiftUI

struct ConversationsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var events: IMEventHub
    @EnvironmentObject private var auth: AuthRepository

    @StateObject private var model = ConversationsViewModel()
    @State private var path = NavigationPath()
    @State private var showCreateGroup = false
    @State private var showAddFriend = false
    @State private var showScanner = false
    @State private var showSearch = false

    var body: some View {
        NavigationStack(path: $path) {
            rootContent
        }
    }

    /// 视图链拆成段：整条链放在一个 body 里会让类型检查超时
    /// （"unable to type-check this expression in reasonable time"）。
    private var rootContent: some View {
        listContent
            .navigationTitle("消息")
            .toolbar { toolbar }
            .searchable(text: $model.searchText,
                        placement: .navigationBarDrawer(displayMode: .automatic),
                        prompt: "搜索会话")
            .modifier(ConversationsNavigationAndSheets(path: $path,
                                                       showCreateGroup: $showCreateGroup,
                                                       showAddFriend: $showAddFriend,
                                                       showScanner: $showScanner,
                                                       showSearch: $showSearch,
                                                       onScanResult: handleScan))
            .task {
                model.bind(env)
                await model.load()
            }
            .refreshable { await model.load() }
            .onChange(of: events.conversationRevision) { _ in
                Task { await model.load() }
            }
            .onChange(of: events.sessionRevision) { _ in
                Task { await model.load() }
            }
    }

    private var listContent: some View {
        Group {
            if auth.backend.availabilityNote != nil {
                unavailableState
            } else if model.items.isEmpty && !model.isLoading {
                emptyState
            } else {
                list
            }
        }
    }

    /// 扫码结果：user → 直接开会话；邀请 → 交给发现页处理；qrLogin / 文本按发现页的语义做轻处理。
    private func handleScan(_ result: ScanResult) {
        switch result {
        case .user(let userID):
            let me = auth.session?.userID ?? ""
            path.append(ChatTarget.direct(peer: userID, title: userID, me: me))
        case .invite:
            env.toast = "已识别到 AIM 邀请二维码，请到「发现 → 扫一扫」确认添加"
        case .qrLogin(let content):
            env.toast = "扫码登录令牌已识别：\(content.prefix(12))…，请到「发现」页确认"
        case .text(let text):
            if text.hasPrefix("http") {
                LinkRouter.open(text)
            } else {
                env.toast = text
            }
        }
    }

    private var list: some View {
        List {
            if let error = model.errorMessage {
                ErrorBanner(message: error, onRetry: { Task { await model.load() } },
                            onDismiss: { model.clearError() })
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }

            ForEach(model.filtered) { item in
                NavigationLink(value: ChatTarget.from(conversation: item)) {
                    ConversationRow(item: item)
                }
                .aimCardRow()
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) {
                        Task { await model.delete(item) }
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                    Button {
                        Task { await model.toggleMute(item) }
                    } label: {
                        Label(item.isMuted ? "恢复提醒" : "免打扰", systemImage: item.isMuted ? "bell" : "bell.slash")
                    }
                    .tint(.orange)
                }
                .swipeActions(edge: .leading, allowsFullSwipe: true) {
                    Button {
                        Task { await model.togglePin(item) }
                    } label: {
                        Label(item.isPinned ? "取消置顶" : "置顶", systemImage: item.isPinned ? "pin.slash" : "pin")
                    }
                    .tint(.blue)
                    if item.unreadCount > 0 {
                        Button {
                            Task { await model.markRead(item) }
                        } label: {
                            Label("标为已读", systemImage: "checkmark.circle")
                        }
                        .tint(.green)
                    }
                }
            }
        }
        .listStyle(.plain)
        .aimListContainer()
        .scrollDismissesKeyboard(.immediately)
    }

    private var emptyState: some View {
        EmptyStateView(icon: "bubble.left.and.bubble.right",
                       title: "还没有会话",
                       message: "去通讯录找同事聊聊，或者扫描二维码加入群聊。",
                       actionTitle: "发起群聊",
                       action: { showCreateGroup = true })
    }

    private var unavailableState: some View {
        ScrollView {
            VStack(spacing: 16) {
                if let note = auth.backend.availabilityNote {
                    SDKUnavailableNotice(note: note)
                }
                EmptyStateView(icon: "bolt.horizontal.circle",
                               title: "IM 能力未就绪",
                               message: "当前构建未链接 AIM SDK，无法读取真实会话。")
                    .frame(height: 320)
            }
        }
        .background(AimTheme.pageBackground)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                showSearch = true
            } label: {
                Image(systemName: "magnifyingglass")
            }
            .accessibilityLabel("搜索")
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button { showCreateGroup = true } label: { Label("发起群聊", systemImage: "person.3") }
                Button { showAddFriend = true } label: { Label("添加朋友", systemImage: "person.badge.plus") }
                Button { showScanner = true } label: { Label("扫一扫", systemImage: "qrcode.viewfinder") }
            } label: {
                Image(systemName: "plus.circle")
            }
        }
    }
}

struct ConversationRow: View {
    let item: ConversationItem

    var body: some View {
        HStack(spacing: 12) {
            ZStack(alignment: .topTrailing) {
                AvatarView(url: item.faceURL, name: item.title, size: 48, square: item.isGroup)
                if item.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.white)
                        .padding(3)
                        .background(Color.orange, in: Circle())
                        .offset(x: 4, y: -2)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(item.title)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    if item.isMuted {
                        Image(systemName: "bell.slash.fill")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 4)
                    Text(Formatters.conversationTime(item.previewTime))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                HStack(spacing: 6) {
                    if !item.draft.isEmpty {
                        Text("[草稿]")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                    if !item.mentionLabel.isEmpty {
                        Text(item.mentionLabel)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                    Text(item.preview.isEmpty ? "暂无消息" : item.preview)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    UnreadBadge(count: item.isMuted ? 0 : item.unreadCount, dot: item.isMuted && item.unreadCount > 0)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// 把 navigationDestination 与三个 sheet 收进一个 ViewModifier，
/// 避免 ConversationsView.body 的修饰符链过长导致类型检查超时。
private struct ConversationsNavigationAndSheets: ViewModifier {
    @Binding var path: NavigationPath
    @Binding var showCreateGroup: Bool
    @Binding var showAddFriend: Bool
    @Binding var showScanner: Bool
    @Binding var showSearch: Bool
    let onScanResult: (ScanResult) -> Void

    func body(content: Content) -> some View {
        content
            .navigationDestination(for: ChatTarget.self) { target in
                ChatView(target: target)
            }
            .sheet(isPresented: $showCreateGroup) {
                CreateGroupView { group in
                    showCreateGroup = false
                    if let group {
                        path.append(ChatTarget.group(id: group.groupID, title: group.displayName))
                    }
                }
            }
            .sheet(isPresented: $showAddFriend) {
                AddFriendView()
            }
            .sheet(isPresented: $showScanner) {
                ScannerSheet { result in
                    showScanner = false
                    onScanResult(result)
                }
            }
            .sheet(isPresented: $showSearch) {
                GlobalSearchView()
            }
    }
}
