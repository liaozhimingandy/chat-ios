import SwiftUI

struct GroupListView: View {
    @ObservedObject var model: ContactsViewModel
    var onCreate: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if model.groups.isEmpty {
                Text("还没有加入任何群聊")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                    .listRowBackground(Color.clear)
            }
            ForEach(model.groups) { group in
                NavigationLink {
                    GroupDetailView(groupID: group.groupID, groupName: group.displayName)
                } label: {
                    HStack(spacing: 12) {
                        AvatarView(url: group.faceURL, name: group.displayName, size: 40, square: true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.displayName)
                            Text("\(group.memberCount) 人")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .navigationTitle("群聊")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    onCreate()
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
    }
}

struct CreateGroupView: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.dismiss) private var dismiss

    let onDone: (GroupInfo?) -> Void

    @State private var groupName = ""
    @State private var friends: [Friend] = []
    @State private var selected: Set<String> = []
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("群名称") {
                    TextField("例如：产品讨论组", text: $groupName)
                }
                Section("选择成员（\(selected.count)）") {
                    if friends.isEmpty {
                        Text("还没有好友可选")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(friends) { friend in
                        Button {
                            if selected.contains(friend.friendUserID) {
                                selected.remove(friend.friendUserID)
                            } else {
                                selected.insert(friend.friendUserID)
                            }
                        } label: {
                            HStack(spacing: 10) {
                                AvatarView(url: friend.faceURL, name: friend.displayName, size: 34)
                                Text(friend.displayName).foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: selected.contains(friend.friendUserID) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected.contains(friend.friendUserID) ? Color.accentColor : Color.secondary)
                            }
                        }
                    }
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red).font(.footnote) }
                }
            }
            .navigationTitle("发起群聊")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { onDone(nil); dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("创建") { Task { await create() } }
                        .disabled(busy || groupName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .task { await loadFriends() }
            .overlay { if busy { LoadingOverlay(text: "正在创建…") } }
        }
    }

    private func loadFriends() async {
        friends = (try? await env.auth.backend.friends()) ?? []
    }

    private func create() async {
        busy = true
        defer { busy = false }
        do {
            let group = try await env.auth.backend.createGroup(name: groupName.trimmingCharacters(in: .whitespaces),
                                                               memberIDs: Array(selected))
            onDone(group)
            dismiss()
        } catch {
            self.error = error.asAimError.displayMessage
        }
    }
}

struct GroupDetailView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var auth: AuthRepository
    @Environment(\.dismiss) private var dismiss

    let groupID: String
    let groupName: String

    @State private var info: GroupInfo?
    @State private var members: [GroupMember] = []
    @State private var loading = true
    @State private var error: String?
    @State private var editingField: EditField?
    @State private var editValue = ""
    @State private var confirmQuit = false
    @State private var confirmDismiss = false
    @State private var showMembers = false
    @State private var showInvite = false
    @State private var showGroupQR = false
    @State private var showChat = false

    enum EditField: String, Identifiable {
        case name, announcement, introduction
        var id: String { rawValue }
        var title: String {
            switch self {
            case .name: return "修改群名称"
            case .announcement: return "修改群公告"
            case .introduction: return "修改群介绍"
            }
        }
    }

    private var me: String { auth.session?.userID ?? "" }
    private var myRole: GroupMember? { members.first { $0.userID == me } }
    private var isOwner: Bool { myRole?.isOwner ?? false }
    private var isAdmin: Bool { (myRole?.isOwner ?? false) || (myRole?.isAdmin ?? false) }

    var body: some View {
        List {
            if let error {
                Section { Text(error).font(.footnote).foregroundStyle(.red) }
            }

            Section {
                HStack(spacing: 14) {
                    AvatarView(url: info?.faceURL ?? "", name: groupName, size: 60, square: true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(info?.displayName ?? groupName).font(.title3.weight(.semibold))
                        Text("群成员 \(info?.memberCount ?? members.count) 人")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        if let owner = members.first(where: { $0.isOwner }) {
                            Text("群主：\(owner.displayName)").font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                }
                .padding(.vertical, 6)
            }

            Section("群成员") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(members.prefix(12)) { member in
                            VStack(spacing: 4) {
                                AvatarView(url: member.faceURL, name: member.displayName, size: 44)
                                Text(member.displayName)
                                    .font(.caption2)
                                    .lineLimit(1)
                                    .frame(width: 54)
                                Text(member.roleLabel)
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if members.count > 12 {
                            Button {
                                showMembers = true
                            } label: {
                                VStack(spacing: 4) {
                                    Image(systemName: "ellipsis")
                                        .font(.title3)
                                        .frame(width: 44, height: 44)
                                        .background(Color(.secondarySystemBackground), in: Circle())
                                    Text("全部").font(.caption2)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
                Button {
                    showMembers = true
                } label: {
                    Label("查看全部成员", systemImage: "person.3")
                }
            }

            Section("群资料") {
                Button {
                    editValue = info?.groupName ?? ""
                    editingField = .name
                } label: {
                    HStack {
                        Text("群名称")
                        Spacer()
                        Text(info?.groupName ?? "").foregroundStyle(.secondary)
                    }
                }
                Button {
                    editValue = info?.notification ?? ""
                    editingField = .announcement
                } label: {
                    HStack {
                        Text("群公告")
                        Spacer()
                        Text((info?.notification ?? "").isEmpty ? "未设置" : info?.notification ?? "")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Button {
                    editValue = info?.introduction ?? ""
                    editingField = .introduction
                } label: {
                    HStack {
                        Text("群介绍")
                        Spacer()
                        Text((info?.introduction ?? "").isEmpty ? "未设置" : info?.introduction ?? "")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            Section {
                Button {
                    showChat = true
                } label: { Label("发消息", systemImage: "bubble.left") }
                Button {
                    Task { await env.callManager.startGroup(groupID: groupID, groupName: info?.displayName ?? groupName, video: false) }
                } label: { Label("群语音通话", systemImage: "phone.badge.waveform") }
                Button {
                    Task { await env.callManager.startGroup(groupID: groupID, groupName: info?.displayName ?? groupName, video: true) }
                } label: { Label("群视频通话", systemImage: "video.badge.waveform") }
                Button {
                    showInvite = true
                } label: { Label("邀请成员", systemImage: "person.badge.plus") }
                Button {
                    showGroupQR = true
                } label: { Label("群二维码", systemImage: "qrcode") }
            }

            Section {
                Button(role: .destructive) {
                    confirmQuit = true
                } label: {
                    Label("退出群聊", systemImage: "figure.walk")
                }
                if isOwner {
                    Button(role: .destructive) {
                        confirmDismiss = true
                    } label: {
                        Label("解散群聊", systemImage: "trash")
                    }
                }
            }
        }
        .navigationTitle(info?.displayName ?? groupName)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(isPresented: $showChat) {
            ChatView(target: .group(id: groupID, title: info?.displayName ?? groupName))
        }
        .sheet(isPresented: $showMembers) {
            GroupMembersView(groupID: groupID, members: members, canManage: isAdmin, me: me,
                             onChanged: { Task { await load() } })
        }
        .sheet(isPresented: $showInvite) {
            InviteMembersView(groupID: groupID, existing: Set(members.map { $0.userID })) {
                Task { await load() }
            }
        }
        .sheet(isPresented: $showGroupQR) {
            GroupQRCodeView(groupID: groupID, groupName: info?.displayName ?? groupName)
        }
        .alert(editingField?.title ?? "", isPresented: Binding(
            get: { editingField != nil },
            set: { if !$0 { editingField = nil } }
        )) {
            TextField("内容", text: $editValue)
            Button("保存") { Task { await save() } }
            Button("取消", role: .cancel) { editingField = nil }
        }
        .confirmationDialog("退出后需要重新被邀请才能加入。", isPresented: $confirmQuit, titleVisibility: .visible) {
            Button("退出群聊", role: .destructive) {
                Task {
                    try? await auth.backend.quitGroup(groupID: groupID)
                    dismiss()
                }
            }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog("解散后所有成员都会被移出，且不可恢复。", isPresented: $confirmDismiss, titleVisibility: .visible) {
            Button("解散群聊", role: .destructive) {
                Task {
                    try? await auth.backend.dismissGroup(groupID: groupID)
                    dismiss()
                }
            }
            Button("取消", role: .cancel) {}
        }
        .task { await load() }
        .overlay { if loading { ProgressView() } }
    }

    private func load() async {
        loading = info == nil
        defer { loading = false }
        do {
            info = try await auth.backend.groupsInfo(ids: [groupID]).first
            members = try await auth.backend.groupMembers(groupID: groupID)
            error = nil
        } catch {
            self.error = error.asAimError.displayMessage
        }
    }

    private func save() async {
        guard let field = editingField else { return }
        do {
            switch field {
            case .name:
                try await auth.backend.updateGroup(groupID: groupID, name: editValue, faceURL: nil, introduction: nil, notification: nil)
            case .announcement:
                try await auth.backend.updateGroup(groupID: groupID, name: nil, faceURL: nil, introduction: nil, notification: editValue)
            case .introduction:
                try await auth.backend.updateGroup(groupID: groupID, name: nil, faceURL: nil, introduction: editValue, notification: nil)
            }
            editingField = nil
            await load()
        } catch {
            self.error = error.asAimError.displayMessage
        }
    }
}

struct GroupMembersView: View {
    @EnvironmentObject private var auth: AuthRepository
    @Environment(\.dismiss) private var dismiss

    let groupID: String
    let members: [GroupMember]
    let canManage: Bool
    let me: String
    var onChanged: () -> Void

    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if let error {
                    Section { Text(error).font(.footnote).foregroundStyle(.red) }
                }
                ForEach(members) { member in
                    HStack(spacing: 12) {
                        AvatarView(url: member.faceURL, name: member.displayName, size: 38)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(member.displayName)
                            Text(member.roleLabel).font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if canManage && member.userID != me {
                            Menu {
                                if member.isAdmin {
                                    Button("取消管理员") {
                                        Task { await setRole(member, level: 20) }
                                    }
                                } else if !member.isOwner {
                                    Button("设为管理员") {
                                        Task { await setRole(member, level: 60) }
                                    }
                                }
                                if !member.isOwner {
                                    Button("移出群聊", role: .destructive) {
                                        Task { await kick(member) }
                                    }
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                            }
                        }
                    }
                }
            }
            .navigationTitle("群成员")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func setRole(_ member: GroupMember, level: Int32) async {
        do {
            try await auth.backend.setGroupMemberRole(groupID: groupID, userID: member.userID, roleLevel: level)
            onChanged()
        } catch {
            self.error = error.asAimError.displayMessage
        }
    }

    private func kick(_ member: GroupMember) async {
        do {
            try await auth.backend.kickGroupMember(groupID: groupID, userID: member.userID, reason: "")
            onChanged()
        } catch {
            self.error = error.asAimError.displayMessage
        }
    }
}

struct InviteMembersView: View {
    @EnvironmentObject private var auth: AuthRepository
    @Environment(\.dismiss) private var dismiss

    let groupID: String
    let existing: Set<String>
    var onDone: () -> Void

    @State private var friends: [Friend] = []
    @State private var selected: Set<String> = []
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            List {
                if let error {
                    Section { Text(error).font(.footnote).foregroundStyle(.red) }
                }
                ForEach(friends.filter { !existing.contains($0.friendUserID) }) { friend in
                    Button {
                        if selected.contains(friend.friendUserID) {
                            selected.remove(friend.friendUserID)
                        } else {
                            selected.insert(friend.friendUserID)
                        }
                    } label: {
                        HStack(spacing: 10) {
                            AvatarView(url: friend.faceURL, name: friend.displayName, size: 34)
                            Text(friend.displayName).foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: selected.contains(friend.friendUserID) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selected.contains(friend.friendUserID) ? Color.accentColor : Color.secondary)
                        }
                    }
                }
                if friends.filter({ !existing.contains($0.friendUserID) }).isEmpty {
                    Text("没有可邀请的好友").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("邀请成员")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("邀请") { Task { await invite() } }
                        .disabled(selected.isEmpty || busy)
                }
            }
            .task {
                friends = (try? await auth.backend.friends()) ?? []
            }
            .overlay { if busy { LoadingOverlay(text: "正在邀请…") } }
        }
    }

    private func invite() async {
        busy = true
        defer { busy = false }
        do {
            try await auth.backend.inviteGroupMembers(groupID: groupID, userIDs: Array(selected), reason: "")
            onDone()
            dismiss()
        } catch {
            self.error = error.asAimError.displayMessage
        }
    }
}
