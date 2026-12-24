import SwiftUI

struct ContactsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var events: IMEventHub
    @EnvironmentObject private var auth: AuthRepository

    @StateObject private var model = ContactsViewModel()
    @State private var showAddFriend = false
    @State private var showCreateGroup = false

    var body: some View {
        NavigationStack {
            List {
                if let error = model.errorMessage {
                    ErrorBanner(message: error, onDismiss: { model.errorMessage = nil })
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }

                Section {
                    NavigationLink {
                        FriendRequestsView(model: model)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "person.crop.circle.badge.plus")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 32, height: 32)
                                .background(Color.orange, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            Text("新的朋友")
                            Spacer()
                            UnreadBadge(count: model.pendingCount)
                        }
                    }

                    NavigationLink {
                        GroupListView(model: model, onCreate: { showCreateGroup = true })
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "person.3.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 32, height: 32)
                                .background(Color.green, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            Text("群聊")
                            Spacer()
                            Text("\(model.groups.count)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                ForEach(model.sections) { section in
                    Section(section.title) {
                        ForEach(section.friends) { friend in
                            NavigationLink {
                                ContactDetailView(friend: friend, model: model)
                            } label: {
                                HStack(spacing: 12) {
                                    AvatarView(url: friend.faceURL, name: friend.displayName, size: 38)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(friend.displayName)
                                        if !friend.remark.isEmpty && !friend.nickname.isEmpty {
                                            Text(friend.nickname)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer()
                                    if friend.isPinned {
                                        Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.orange)
                                    }
                                }
                            }
                        }
                    }
                }

                if model.friends.isEmpty && !model.isLoading {
                    Section {
                        VStack(spacing: 10) {
                            Image(systemName: "person.2.slash").font(.largeTitle).foregroundStyle(.tertiary)
                            Text(auth.backend.availabilityNote ?? "还没有联系人")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            Button("添加朋友") { showAddFriend = true }
                                .buttonStyle(.bordered)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .aimListContainer()
            .navigationTitle("通讯录")
            .searchable(text: $model.searchText, prompt: "搜索昵称、用户名或用户 ID")
            .refreshable { await model.load() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { showAddFriend = true } label: { Label("添加朋友", systemImage: "person.badge.plus") }
                        Button { showCreateGroup = true } label: { Label("发起群聊", systemImage: "person.3") }
                    } label: {
                        Image(systemName: "plus.circle")
                    }
                }
            }
            .task {
                model.bind(env)
                await model.load()
            }
            .onChange(of: events.friendshipRevision) { _ in
                Task { await model.load() }
            }
            .onChange(of: events.groupRevision) { _ in
                Task { await model.load() }
            }
            .sheet(isPresented: $showAddFriend) {
                AddFriendView { userID, message in
                    await model.addFriend(userID: userID, message: message)
                }
            }
            .sheet(isPresented: $showCreateGroup) {
                CreateGroupView { group in
                    showCreateGroup = false
                    if group != nil { Task { await model.load() } }
                }
            }
        }
    }
}

struct ContactDetailView: View {
    let friend: Friend
    @ObservedObject var model: ContactsViewModel

    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var auth: AuthRepository
    @Environment(\.dismiss) private var dismiss

    @State private var showChat = false
    @State private var remarkInput = ""
    @State private var showRemarkEditor = false
    @State private var confirmDelete = false
    @State private var blacklistDone = false

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    AvatarView(url: friend.faceURL, name: friend.displayName, size: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(friend.displayName).font(.title3.weight(.semibold))
                        Text(friend.friendUserID).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 6)
            }

            Section {
                Button {
                    showChat = true
                } label: {
                    Label("发消息", systemImage: "bubble.left.and.bubble.right")
                }
                Button {
                    Task { await env.callManager.start(peerID: friend.friendUserID, peerName: friend.displayName, video: false) }
                } label: {
                    Label("语音通话", systemImage: "phone")
                }
                Button {
                    Task { await env.callManager.start(peerID: friend.friendUserID, peerName: friend.displayName, video: true) }
                } label: {
                    Label("视频通话", systemImage: "video")
                }
            }

            Section {
                Button {
                    remarkInput = friend.remark
                    showRemarkEditor = true
                } label: {
                    HStack {
                        Text("设置备注")
                        Spacer()
                        Text(friend.remark.isEmpty ? "未设置" : friend.remark)
                            .foregroundStyle(.secondary)
                    }
                }
                if !friend.tags.isEmpty {
                    HStack {
                        Text("标签")
                        Spacer()
                        Text(friend.tags.joined(separator: "、")).foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                Button(role: .destructive) {
                    Task {
                        if await model.addToBlacklist(friend.friendUserID) {
                            blacklistDone = true
                        }
                    }
                } label: {
                    Label(blacklistDone ? "已加入黑名单" : "加入黑名单", systemImage: "hand.raised")
                }
                .disabled(blacklistDone)

                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Label("删除好友", systemImage: "person.badge.minus")
                }
            }
        }
        .navigationTitle("联系人")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showChat) {
            ChatView(target: .direct(peer: friend.friendUserID, title: friend.displayName, me: auth.session?.userID ?? ""))
        }
        .alert("设置备注", isPresented: $showRemarkEditor) {
            TextField("备注名", text: $remarkInput)
            Button("保存") {
                Task { await model.updateRemark(friend, remark: remarkInput) }
            }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("删除好友后，聊天记录仍保留在本机。", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("删除好友", role: .destructive) {
                Task {
                    await model.deleteFriend(friend)
                    dismiss()
                }
            }
            Button("取消", role: .cancel) {}
        }
    }
}

struct FriendRequestsView: View {
    @ObservedObject var model: ContactsViewModel
    @State private var filterPending = true

    private var items: [FriendRequest] {
        filterPending ? model.applications.filter { $0.isPending } : model.applications
    }

    var body: some View {
        List {
            Picker("筛选", selection: $filterPending) {
                Text("待处理").tag(true)
                Text("全部").tag(false)
            }
            .pickerStyle(.segmented)
            .listRowBackground(Color.clear)

            ForEach(items) { application in
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        AvatarView(url: application.faceURL, name: application.nickname.isEmpty ? application.fromUserID : application.nickname, size: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(application.nickname.isEmpty ? application.fromUserID : application.nickname)
                            Text(application.reqMsg.isEmpty ? "请求添加你为好友" : application.reqMsg)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !application.isPending {
                            Text(application.handleResult > 0 ? "已通过" : "已拒绝")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if application.isPending {
                        HStack(spacing: 10) {
                            Button("拒绝") {
                                Task { await model.respond(application, accept: false) }
                            }
                            .buttonStyle(.bordered)
                            Button("通过") {
                                Task { await model.respond(application, accept: true) }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .controlSize(.small)
                    }
                }
                .padding(.vertical, 4)
            }

            if items.isEmpty {
                Text(filterPending ? "没有待处理的好友申请" : "暂无好友申请")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                    .listRowBackground(Color.clear)
            }
        }
        .navigationTitle("新的朋友")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.load() }
    }
}

struct AddFriendView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var userID = ""
    @State private var message = "你好，我想加你为好友"
    @State private var busy = false
    @State private var error: String?
    @State private var success = false
    @State private var showScanner = false

    var onSubmit: ((String, String) async -> Bool)?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("对方用户名或用户 ID", text: $userID)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("验证信息", text: $message)
                } footer: {
                    Text("支持按用户名（例如 zhangsan，不区分大小写）或用户 ID 添加好友，不需要手机号或邮箱。")
                }

                if let error {
                    Section { Text(error).foregroundStyle(.red).font(.footnote) }
                }
                if success {
                    Section { Label("好友申请已发送", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                }

                Section {
                    Button {
                        showScanner = true
                    } label: {
                        Label("扫描二维码", systemImage: "qrcode.viewfinder")
                    }
                }
            }
            .navigationTitle("添加朋友")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("发送") {
                        Task {
                            busy = true
                            defer { busy = false }
                            error = nil
                            let ok = await onSubmit?(userID, message) ?? false
                            success = ok
                            if ok { dismiss() }
                        }
                    }
                    .disabled(busy || userID.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .sheet(isPresented: $showScanner) {
                ScannerSheet { result in
                    showScanner = false
                    if case .user(let id) = result { userID = id }
                }
            }
        }
    }
}
