import SwiftUI

struct MeView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var auth: AuthRepository
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var callHistory: CallHistoryStore

    @State private var showProfileEditor = false
    @State private var showAccountSwitcher = false
    @State private var showQR = false
    @State private var confirmLogout = false

    private var session: AccountSession? { auth.session }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        showProfileEditor = true
                    } label: {
                        HStack(spacing: 14) {
                            AvatarView(url: session?.faceURL ?? "", name: session?.nickname ?? "我", size: 62)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(session?.nickname.isEmpty == false ? session!.nickname : (session?.userID ?? "未登录"))
                                    .font(.title3.weight(.semibold))
                                    .foregroundStyle(.primary)
                                Text(session?.userID ?? "")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                if session?.fromAccountCenter == true {
                                    Label("账户中心已认证", systemImage: "checkmark.seal.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.green)
                                }
                            }
                            Spacer()
                            Image(systemName: "qrcode")
                                .font(.title3)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                }

                Section {
                    NavigationLink {
                        AccountSecurityView()
                    } label: {
                        SettingsRow(title: "账号与安全", icon: "lock.shield.fill", iconTint: .blue)
                    }
                    NavigationLink {
                        DevicesView()
                    } label: {
                        SettingsRow(title: "登录设备管理", icon: "laptopcomputer.and.iphone", iconTint: .indigo)
                    }
                    NavigationLink {
                        PrivacyView()
                    } label: {
                        SettingsRow(title: "隐私", icon: "hand.raised.fill", iconTint: .purple)
                    }
                    NavigationLink {
                        ChatSettingsView()
                    } label: {
                        SettingsRow(title: "聊天", icon: "bubble.left.and.bubble.right.fill", iconTint: .cyan)
                    }
                    NavigationLink {
                        NotificationSettingsView()
                    } label: {
                        SettingsRow(title: "通知", icon: "bell.badge.fill", iconTint: .red)
                    }
                }

                Section {
                    NavigationLink {
                        GeneralSettingsView()
                    } label: {
                        SettingsRow(title: "通用", icon: "gearshape.fill", iconTint: .gray)
                    }
                    NavigationLink {
                        StorageSettingsView()
                    } label: {
                        SettingsRow(title: "存储空间", icon: "internaldrive.fill", iconTint: .brown)
                    }
                    NavigationLink {
                        CallHistoryView()
                    } label: {
                        SettingsRow(title: "通话记录", icon: "phone.arrow.up.right.fill", iconTint: .green,
                                    detail: callHistory.entries.isEmpty ? nil : "\(callHistory.entries.count)")
                    }
                }

                Section {
                    NavigationLink {
                        HelpView()
                    } label: {
                        SettingsRow(title: "帮助与反馈", icon: "questionmark.circle.fill", iconTint: .orange)
                    }
                    NavigationLink {
                        AboutView()
                    } label: {
                        SettingsRow(title: "关于 AIM", icon: "info.circle.fill", iconTint: .teal,
                                    detail: AppConfig.versionDisplay)
                    }
                }

                Section {
                    Button {
                        showAccountSwitcher = true
                    } label: {
                        SettingsRow(title: "切换账号", icon: "person.2.circle.fill", iconTint: .orange, detail: "\(auth.savedAccounts.count) 个")
                    }
                    Button(role: .destructive) {
                        confirmLogout = true
                    } label: {
                        SettingsRow(title: "退出登录", icon: "rectangle.portrait.and.arrow.right", iconTint: .red, showsChevron: false)
                    }
                }
            }
            .navigationTitle("我的")
            .sheet(isPresented: $showProfileEditor) {
                ProfileEditView()
            }
            .sheet(isPresented: $showAccountSwitcher) {
                AccountSwitcherView()
            }
            .sheet(isPresented: $showQR) {
                if let session {
                    MyQRCodeView(userID: session.userID,
                                 name: session.nickname.isEmpty ? session.userID : session.nickname,
                                 faceURL: session.faceURL)
                }
            }
            .confirmationDialog("退出后本机将不再保留登录状态，聊天记录保留在本机。", isPresented: $confirmLogout, titleVisibility: .visible) {
                Button("退出登录", role: .destructive) {
                    Task { await auth.logout() }
                }
                Button("取消", role: .cancel) {}
            }
            .task { await auth.refreshProfile() }
        }
    }
}

struct ProfileEditView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var auth: AuthRepository
    @Environment(\.dismiss) private var dismiss

    @State private var nickname = ""
    @State private var faceURL = ""
    @State private var saving = false
    @State private var error: String?
    @State private var info: AimUser?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Spacer()
                        AvatarView(url: faceURL, name: nickname.isEmpty ? "我" : nickname, size: 82)
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }

                Section("昵称") {
                    TextField("昵称", text: $nickname)
                }
                Section {
                    TextField("头像 URL（https）", text: $faceURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                } footer: {
                    Text("头像上传依赖媒体接口；当前版本只支持填写已上传图片的 URL。")
                }

                if let info {
                    Section("账号信息") {
                        KeyValueRow(label: "userID", value: info.userID)
                        KeyValueRow(label: "注册时间", value: Formatters.chatTimestamp(info.createTime))
                    }
                }

                if let error {
                    Section { Text(error).font(.footnote).foregroundStyle(.red) }
                }
            }
            .navigationTitle("个人资料")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { Task { await save() } }
                        .disabled(saving)
                }
            }
            .task { await load() }
            .overlay { if saving { LoadingOverlay(text: "保存中…") } }
        }
    }

    private func load() async {
        nickname = auth.session?.nickname ?? ""
        faceURL = auth.session?.faceURL ?? ""
        if let userID = auth.session?.userID,
           let users = try? await auth.backend.usersInfo(ids: [userID]),
           let me = users.first {
            info = me
            if nickname.isEmpty { nickname = me.nickname }
            if faceURL.isEmpty { faceURL = me.faceURL }
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            try await auth.backend.updateSelfInfo(nickname: nickname.trimmingCharacters(in: .whitespaces),
                                                 faceURL: faceURL.trimmingCharacters(in: .whitespaces))
            auth.updateSession { session in
                session.nickname = nickname
                session.faceURL = faceURL
            }
            env.toast = "资料已更新"
            dismiss()
        } catch {
            self.error = error.asAimError.displayMessage
        }
    }
}

struct AccountSwitcherView: View {
    @EnvironmentObject private var auth: AuthRepository
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(auth.savedAccounts) { account in
                    Button {
                        Task {
                            await auth.switchTo(userID: account.userID)
                            dismiss()
                        }
                    } label: {
                        HStack(spacing: 12) {
                            AvatarView(url: account.faceURL, name: account.nickname.isEmpty ? account.userID : account.nickname, size: 42)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(account.nickname.isEmpty ? account.userID : account.nickname)
                                    .foregroundStyle(.primary)
                                Text(account.userID).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if auth.session?.userID == account.userID {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            }
                        }
                    }
                }
                .onDelete { indexSet in
                    let targets = indexSet.map { auth.savedAccounts[$0] }
                    Task {
                        for target in targets {
                            await auth.forgetAccount(target.userID)
                        }
                    }
                }
            }
            .navigationTitle("切换账号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .overlay {
                if auth.savedAccounts.isEmpty {
                    Text("没有其他已保存账号").font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }
}
