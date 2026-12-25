import SwiftUI
import PhotosUI
import UIKit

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
                                Text((session?.userName.isEmpty == false) ? "@\(session?.userName ?? "")" : "未设置用户名")
                                    .font(.footnote)
                                    .foregroundStyle((session?.userName.isEmpty == false) ? .secondary : .tertiary)
                                Text("用户 ID：\(session?.userID ?? "")")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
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
                        StickerMarketView()
                    } label: {
                        SettingsRow(title: "表情市场", icon: "face.smiling.inverse", iconTint: .yellow)
                    }
                    NavigationLink {
                        StickerManageView()
                    } label: {
                        SettingsRow(title: "表情管理", icon: "square.grid.2x2.fill", iconTint: .mint)
                    }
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
            .aimListContainer()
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
                                 faceURL: session.faceURL,
                                 userName: session.userName)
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


/// 用户名（user_name）编辑区块。
/// 与昵称完全分开、允许为空；格式与唯一性最终由服务端判定，本地只给出即时提示。
private struct ProfileUserNameSection: View {
    @Binding var draft: String
    let saved: String
    let hint: String
    let busy: Bool
    let onSave: (String) -> Void
    let onChange: (String) -> Void

    var body: some View {
        Section {
            TextField("例如 zhangsan", text: $draft)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onChange(of: draft) { newValue in
                    onChange(newValue)
                }
            HStack {
                Button(saved.isEmpty ? "设置用户名" : "修改用户名") {
                    onSave(draft)
                }
                .disabled(busy || draft.trimmingCharacters(in: .whitespaces).isEmpty)
                if !saved.isEmpty {
                    Spacer()
                    Button("清除用户名", role: .destructive) {
                        onSave("")
                    }
                    .disabled(busy)
                }
            }
        } header: {
            Text("用户名")
        } footer: {
            Text(footerText)
        }
    }

    private var footerText: String {
        if !hint.isEmpty { return hint }
        let rule = "3-32 位，字母开头，只能包含英文字母、数字与下划线；不区分大小写，全局唯一。"
        if saved.isEmpty {
            return "当前未设置用户名（不影响登录、聊天与好友功能）。" + rule
        }
        return "当前用户名：@" + saved + "。" + rule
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

    // 头像：点选 → 微信式全屏裁剪页 → 裁剪压缩后立即上传并写回个人资料
    @State private var avatarItem: PhotosPickerItem?
    @State private var cropImage: UIImage?
    @State private var uploadingAvatar = false

    // 用户名（user_name）：与昵称完全分开，可为空。格式与唯一性由服务端最终判定，
    // 本地只做即时输入提示，避免把客户端的宽松判断当成权威规则。
    @State private var userNameDraft = ""
    @State private var userNameSaved = ""
    @State private var userNameHint = ""
    @State private var userNameBusy = false

    private static let userNamePattern = "^[A-Za-z][A-Za-z0-9_]{2,31}$"

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Spacer()
                        PhotosPicker(selection: $avatarItem, matching: .images) {
                            ZStack(alignment: .bottomTrailing) {
                                AvatarView(url: faceURL, name: nickname.isEmpty ? "我" : nickname, size: 82)
                                Image(systemName: "camera.fill")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 26, height: 26)
                                    .background(Color.accentColor, in: Circle())
                                    .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 2))
                                    .offset(x: 2, y: 2)
                            }
                        }
                        .disabled(uploadingAvatar)
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                    HStack {
                        Spacer()
                        Text(uploadingAvatar ? "头像上传中…" : "点击头像从相册选择")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }

                Section("昵称") {
                    TextField("昵称", text: $nickname)
                }
                Section {
                    TextField("头像 URL（高级）", text: $faceURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                } footer: {
                    Text("点头像可从相册选图并裁剪，确认后立即上传；也可以直接填写已上传图片的 URL。")
                }

                ProfileUserNameSection(draft: $userNameDraft,
                                       saved: userNameSaved,
                                       hint: userNameHint,
                                       busy: userNameBusy,
                                       onSave: { value in Task { await saveUserName(value) } },
                                       onChange: { value in Task { await checkUserNameDraft(value) } })

                if let info {
                    Section("账号信息") {
                        KeyValueRow(label: "用户名", value: userNameSaved.isEmpty ? "未设置" : "@\(userNameSaved)")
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
            .onChange(of: avatarItem) { item in
                guard let item else { return }
                Task { @MainActor in
                    defer { avatarItem = nil }
                    guard let data = try? await item.loadTransferable(type: Data.self),
                          let picked = UIImage(data: data) else {
                        self.error = "图片读取失败，请重新选择"
                        return
                    }
                    self.error = nil
                    cropImage = picked.normalizedForCrop()
                }
            }
            .fullScreenCover(isPresented: Binding(
                get: { cropImage != nil },
                set: { shown in if !shown && !uploadingAvatar { cropImage = nil } }
            )) {
                if let image = cropImage {
                    AvatarCropView(
                        image: image,
                        busy: uploadingAvatar,
                        onCancel: { if !uploadingAvatar { cropImage = nil } },
                        onConfirm: { cropped in Task { await applyAvatar(cropped) } }
                    )
                }
            }
        }
    }

    /// 裁剪结果直接上传并写回资料，省掉再点一次「保存」（与微信一致）。
    private func applyAvatar(_ image: UIImage) async {
        uploadingAvatar = true
        defer { uploadingAvatar = false }
        guard let data = image.avatarJPEGData() else {
            error = "头像处理失败，请重试"
            return
        }
        do {
            // 头像走服务端专用接口：对象以 group_name=avatar 永久保留，不参与聊天媒体按天清理。
            let uploadedURL = try await auth.uploadAvatar(imageData: data, contentType: "image/jpeg")
            let trimmedNickname = nickname.trimmingCharacters(in: .whitespaces)
            try await auth.backend.updateSelfInfo(nickname: trimmedNickname, faceURL: uploadedURL)
            faceURL = uploadedURL
            auth.updateSession { session in
                session.faceURL = uploadedURL
                if !trimmedNickname.isEmpty { session.nickname = trimmedNickname }
            }
            cropImage = nil
            env.toast = "头像已更新"
        } catch {
            self.error = error.asAimError.displayMessage
        }
    }

    private func load() async {
        nickname = auth.session?.nickname ?? ""
        faceURL = auth.session?.faceURL ?? ""
        userNameSaved = auth.session?.userName ?? ""
        userNameDraft = userNameSaved
        if let state = try? await auth.backend.myUserName() {
            userNameSaved = state.userName
            userNameDraft = state.userName
            auth.updateSession { $0.userName = state.userName }
        }
        if let userID = auth.session?.userID,
           let users = try? await auth.backend.usersInfo(ids: [userID]),
           let me = users.first {
            info = me
            if nickname.isEmpty { nickname = me.nickname }
            if faceURL.isEmpty { faceURL = me.faceURL }
        }
    }

    private func checkUserNameDraft(_ input: String) async {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        userNameHint = ""
        guard !value.isEmpty else { return }
        guard value.range(of: Self.userNamePattern, options: .regularExpression) != nil else {
            userNameHint = "用户名需 3–32 位，字母开头，只能包含英文字母、数字与下划线。"
            return
        }
        do {
            let result = try await auth.checkUserName(value)
            if result.available {
                userNameHint = "用户名可用"
            } else if result.reason == "taken" {
                userNameHint = "该用户名已被占用"
            } else if result.reason == "reserved" {
                userNameHint = "该用户名为系统保留字"
            } else {
                userNameHint = "用户名格式不正确"
            }
        } catch {
            userNameHint = error.asAimError.displayMessage
        }
    }

    private func saveUserName(_ input: String) async {
        userNameBusy = true
        defer { userNameBusy = false }
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let saved = try await auth.setUserName(value)
            userNameSaved = saved
            userNameDraft = saved
            userNameHint = saved.isEmpty ? "" : "用户名已保存"
            info = nil
            await load()
            env.toast = saved.isEmpty ? "已清除用户名" : "用户名已更新为 @\(saved)"
        } catch {
            // 失败时服务端不落库，这里回读原值，避免界面显示成"已修改"
            userNameHint = error.asAimError.displayMessage
            await auth.refreshUserName()
            userNameSaved = auth.session?.userName ?? userNameSaved
            userNameDraft = userNameSaved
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
