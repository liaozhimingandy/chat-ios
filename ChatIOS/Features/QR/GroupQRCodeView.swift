import SwiftUI
import UIKit

/// 群二维码：创建 / 重新生成 / 撤销 / 刷新状态，以及有效期、次数、是否需要审核的配置。
///
/// 只有群主和管理员能生成（服务端返回 1905），客户端不做本地权限推断。
struct GroupQRCodeView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var auth: AuthRepository
    @Environment(\.dismiss) private var dismiss

    let groupID: String
    let groupName: String

    @State private var invite: QrInvite?
    @State private var image: UIImage?
    /// 整张群名片（群名+二维码+说明），保存/分享直接用它
    @State private var card: UIImage?
    @State private var config = GroupInviteConfig.standard
    @State private var showConfig = false
    @State private var loading = true
    @State private var busy = false
    @State private var error: String?
    @State private var confirmRegenerate = false
    @State private var confirmRevoke = false

    private var service: InviteService {
        InviteService(backend: auth.backend, userID: auth.session?.userID ?? "")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let invite {
                        QRNameCardView(qr: image,
                                       title: groupName,
                                       subtitle: "群聊邀请",
                                       footer: "扫一扫上面的二维码图案，加入群聊",
                                       avatarURL: "",
                                       card: $card)
                        InviteInfoList(invite: invite)
                        if !invite.isUsable() {
                            QRBanner(text: "该二维码已失效（过期、被撤销或次数用完），请重新生成。", level: .warning)
                        }
                        QRShareActions(image: card, link: invite.inviteURL) { env.toast = $0 }

                        HStack(spacing: 10) {
                            Button {
                                confirmRegenerate = true
                            } label: {
                                Label("重新生成", systemImage: "arrow.triangle.2.circlepath")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .disabled(busy)

                            Button {
                                config = GroupInviteConfig(
                                    expiry: config.expiry,
                                    usage: config.usage,
                                    approvalRequired: config.approvalRequired
                                )
                                showConfig = true
                            } label: {
                                Label("修改配置", systemImage: "slider.horizontal.3")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .disabled(busy)
                        }

                        HStack(spacing: 10) {
                            Button {
                                Task { await syncStatus() }
                            } label: {
                                Label("刷新状态", systemImage: "arrow.clockwise")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .disabled(busy)

                            if invite.inviteID > 0 {
                                Button(role: .destructive) {
                                    confirmRevoke = true
                                } label: {
                                    Label("撤销", systemImage: "trash")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                                .disabled(busy)
                            }
                        }
                    } else if loading {
                        ProgressView("正在生成群二维码…").padding(.top, 40)
                    } else {
                        VStack(spacing: 12) {
                            Image(systemName: "qrcode")
                                .font(.system(size: 52, weight: .light))
                                .foregroundStyle(.tertiary)
                            Text("还没有群二维码").font(.headline)
                            Text("生成后可以把二维码或邀请链接发给别人，扫码即可申请加入本群。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                            Button {
                                showConfig = true
                            } label: {
                                Label("生成群二维码", systemImage: "qrcode")
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .padding(24)
                    }

                    if let error {
                        if invite == nil {
                            QRBanner(text: error, level: .error,
                                     action: ("重试", { Task { await generate() } }))
                        } else {
                            QRBanner(text: error, level: .error)
                        }
                    }

                    Text("当前配置：\(config.summary)。重新生成会让旧群二维码立即失效；有效期与次数由服务端校验。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("群二维码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .overlay { if busy { LoadingOverlay(text: "处理中…") } }
            .task { await load() }
            .sheet(isPresented: $showConfig) {
                GroupInviteConfigSheet(config: config) { newConfig, regenerate in
                    config = newConfig
                    showConfig = false
                    if regenerate || invite == nil {
                        Task { await generate() }
                    }
                }
            }
            .confirmationDialog("重新生成会让旧群二维码立即失效，已分享出去的将无法再加入。",
                                isPresented: $confirmRegenerate,
                                titleVisibility: .visible) {
                Button("重新生成", role: .destructive) { Task { await generate() } }
                Button("取消", role: .cancel) {}
            }
            .confirmationDialog("撤销后该群二维码立即失效。", isPresented: $confirmRevoke, titleVisibility: .visible) {
                Button("撤销二维码", role: .destructive) { Task { await revoke() } }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private func load() async {
        loading = invite == nil
        defer { loading = false }
        if let cached = service.cachedGroupInvite(groupID) {
            config = GroupInviteConfig(expiry: config.expiry,
                                       usage: config.usage,
                                       approvalRequired: cached.approvalRequired)
            apply(cached)
            return
        }
        do {
            let created = try await service.createGroupInvite(groupID: groupID, config: config)
            apply(created)
            error = nil
        } catch {
            self.error = InviteService.describe(error)
        }
    }

    private func generate() async {
        busy = true
        defer { busy = false }
        do {
            let created = try await service.createGroupInvite(groupID: groupID, config: config, replaceExisting: true)
            apply(created)
            error = nil
            env.toast = "群二维码已更新"
        } catch {
            self.error = InviteService.describe(error)
        }
    }

    private func syncStatus() async {
        guard let current = invite else { return }
        busy = true
        defer { busy = false }
        do {
            if let updated = try await service.syncGroupInvite(groupID: groupID, current: current) {
                apply(updated)
                env.toast = "已是最新状态"
            } else {
                invite = nil
                image = nil
                env.toast = "该二维码已失效"
            }
            error = nil
        } catch {
            self.error = InviteService.describe(error)
        }
    }

    private func revoke() async {
        guard let current = invite, current.inviteID > 0 else { return }
        busy = true
        defer { busy = false }
        do {
            _ = try await service.revokeGroupInvite(groupID: groupID, inviteID: current.inviteID)
            invite = nil
            image = nil
            error = nil
            env.toast = "群二维码已撤销"
        } catch {
            self.error = InviteService.describe(error)
        }
    }

    private func apply(_ invite: QrInvite) {
        self.invite = invite
        self.image = QRCodeRenderer.image(for: invite.inviteURL)
    }
}

/// 群二维码配置面板：有效期 / 使用次数 / 是否需要审核。
struct GroupInviteConfigSheet: View {
    @Environment(\.dismiss) private var dismiss

    let current: GroupInviteConfig
    var onConfirm: (GroupInviteConfig, Bool) -> Void

    @State private var expiry: InviteExpiryOption
    @State private var usage: InviteUsageOption
    @State private var approvalRequired: Bool

    init(config: GroupInviteConfig, onConfirm: @escaping (GroupInviteConfig, Bool) -> Void) {
        self.current = config
        self.onConfirm = onConfirm
        _expiry = State(initialValue: config.expiry)
        _usage = State(initialValue: config.usage)
        _approvalRequired = State(initialValue: config.approvalRequired)
    }

    private var draft: GroupInviteConfig {
        GroupInviteConfig(expiry: expiry, usage: usage, approvalRequired: approvalRequired)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("有效期") {
                    ForEach(InviteExpiryOption.allCases) { option in
                        optionRow(title: option.label, selected: expiry == option) { expiry = option }
                    }
                }
                Section("使用次数") {
                    ForEach(InviteUsageOption.allCases) { option in
                        optionRow(title: option.label, selected: usage == option) { usage = option }
                    }
                }
                Section {
                    Toggle("加入需要审核", isOn: $approvalRequired)
                } footer: {
                    Text("开启后，扫码申请入群会被放进群主的审核列表，而不是直接进群。")
                }
            }
            .navigationTitle("群二维码配置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确定") {
                        onConfirm(draft, draft != current)
                    }
                }
            }
        }
    }

    private func optionRow(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).foregroundStyle(.primary)
                Spacer()
                if selected {
                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
    }
}
