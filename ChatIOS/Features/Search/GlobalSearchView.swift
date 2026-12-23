import SwiftUI

/// 全局搜索：好友、群聊、已加载会话。
///
/// 与 Android 的搜索页口径一致——这一层只做本地过滤（好友 / 群 / 会话标题）。
/// 消息全文检索按会话进行，入口在聊天页的放大镜（`ChatSearchView`），
/// 检索范围是本机已同步并持久化的消息，不假称服务端全文搜索。
struct GlobalSearchView: View {
    @EnvironmentObject private var auth: AuthRepository
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var friends: [Friend] = []
    @State private var groups: [GroupInfo] = []
    @State private var conversations: [SDKConversation] = []
    @State private var loading = false
    @State private var error: String?

    private var me: String { auth.session?.userID ?? "" }

    private var keyword: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var matchedFriends: [Friend] {
        guard !keyword.isEmpty else { return [] }
        return friends.filter {
            $0.displayName.lowercased().contains(keyword)
                || $0.friendUserID.lowercased().contains(keyword)
        }
    }

    private var matchedGroups: [GroupInfo] {
        guard !keyword.isEmpty else { return [] }
        return groups.filter {
            $0.displayName.lowercased().contains(keyword) || $0.groupID.lowercased().contains(keyword)
        }
    }

    private var matchedConversations: [SDKConversation] {
        guard !keyword.isEmpty else { return [] }
        return conversations.filter { conversation in
            if conversation.showName.lowercased().contains(keyword) { return true }
            return ConversationsViewModel.preview(conversation.latestMsg).lowercased().contains(keyword)
        }
    }

    private var hasResult: Bool {
        !matchedFriends.isEmpty || !matchedGroups.isEmpty || !matchedConversations.isEmpty
    }

    var body: some View {
        NavigationStack {
            List {
                if loading && conversations.isEmpty && friends.isEmpty {
                    HStack { ProgressView(); Text("加载中…").font(.footnote) }
                }

                if let error {
                    Section {
                        Text(error).font(.footnote).foregroundStyle(.red)
                        Button("重试") { Task { await load() } }
                    }
                }

                if !matchedFriends.isEmpty {
                    Section("好友") {
                        ForEach(matchedFriends) { friend in
                            NavigationLink(value: ChatTarget.direct(peer: friend.friendUserID,
                                                                    title: friend.displayName,
                                                                    me: me)) {
                                row(title: friend.displayName, subtitle: friend.friendUserID, url: friend.faceURL)
                            }
                        }
                    }
                }

                if !matchedGroups.isEmpty {
                    Section("群聊") {
                        ForEach(matchedGroups) { group in
                            NavigationLink(value: ChatTarget.group(id: group.groupID, title: group.displayName)) {
                                row(title: group.displayName,
                                    subtitle: "\(group.memberCount) 人",
                                    url: group.faceURL,
                                    square: true)
                            }
                        }
                    }
                }

                if !matchedConversations.isEmpty {
                    Section("会话") {
                        ForEach(matchedConversations, id: \.conversationID) { conversation in
                            NavigationLink(value: target(for: conversation)) {
                                row(title: conversation.showName.isEmpty ? "会话" : conversation.showName,
                                    subtitle: ConversationsViewModel.preview(conversation.latestMsg),
                                    url: conversation.faceURL,
                                    square: ConversationIDs.isGroup(conversation.conversationID))
                            }
                        }
                    }
                }

                if keyword.isEmpty {
                    Section {
                        Text("输入关键词开始搜索好友、群聊或会话")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } footer: {
                        Text("这里搜索好友、群聊和会话；消息内容请进入对应聊天后用右上角放大镜「查找聊天记录」。")
                    }
                } else if !hasResult && !loading {
                    Section {
                        Text("没有匹配结果").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索好友、群聊或会话")
            .navigationDestination(for: ChatTarget.self) { target in
                ChatView(target: target)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task { await load() }
        }
    }

    private func row(title: String, subtitle: String, url: String, square: Bool = false) -> some View {
        HStack(spacing: 12) {
            AvatarView(url: url, name: title, size: 40, square: square)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }

    private func target(for conversation: SDKConversation) -> ChatTarget {
        let isGroup = ConversationIDs.isGroup(conversation.conversationID)
        if isGroup {
            return ChatTarget.group(id: ConversationIDs.groupID(of: conversation.conversationID),
                                    title: conversation.showName.isEmpty ? "群聊" : conversation.showName)
        }
        return ChatTarget.direct(peer: ConversationIDs.peer(of: conversation.conversationID, me: me),
                                 title: conversation.showName.isEmpty ? "会话" : conversation.showName,
                                 me: me)
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            friends = try await auth.backend.friends()
            groups = try await auth.backend.groups()
            conversations = try await auth.backend.conversations()
            error = nil
        } catch {
            self.error = error.asAimError.displayMessage
        }
    }
}
