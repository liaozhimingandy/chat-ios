import SwiftUI

/// 扫码 / 点链接之后的邀请确认页：先 resolve 拿到服务端真相，再决定按钮形态。
///
/// 关键点：不信任二维码里的内容——昵称、群名、是否需要审核、还能不能加，
/// 全部以 `im.resolveInvite` 的返回为准。
struct InvitePreviewView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var auth: AuthRepository
    @Environment(\.dismiss) private var dismiss

    /// token 或原始链接（两者都能被 SDK 接受）。
    let tokenOrURL: String
    var onFinished: ((String) -> Void)?

    @State private var resolved: ResolvedInvite?
    @State private var relation: InviteRelation = .none
    @State private var loading = true
    @State private var busy = false
    @State private var error: String?
    @State private var doneText: String?

    private var service: InviteService {
        InviteService(backend: auth.backend, userID: auth.session?.userID ?? "")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if let resolved {
                        targetCard(resolved)
                        if !resolved.isUsable() {
                            QRBanner(text: "该邀请已失效（过期、被撤销或次数用完），请联系对方重新获取。", level: .warning)
                        }
                        actionArea(resolved)
                    } else if loading {
                        ProgressView("正在读取邀请信息…").padding(.top, 60)
                    }

                    if let error {
                        QRBanner(text: error, level: .error,
                                 action: ("重试", { Task { await load() } }))
                    }
                    if let doneText {
                        QRBanner(text: doneText, level: .success)
                    }

                    Text("邀请信息由 AIM 服务端实时校验，二维码里的文字不作为依据。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("邀请")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .overlay { if busy { LoadingOverlay(text: "处理中…") } }
            .task { await load() }
        }
    }

    // MARK: - 子视图

    @ViewBuilder
    private func targetCard(_ invite: ResolvedInvite) -> some View {
        VStack(spacing: 12) {
            if invite.isFriendInvite, let user = invite.user {
                AvatarView(url: user.faceURL, name: user.displayName, size: 72)
                Text(user.displayName).font(.title3.weight(.semibold))
                Text(user.userID).font(.footnote).foregroundStyle(.secondary)
                Text("想加你为好友").font(.footnote).foregroundStyle(.secondary)
            } else if invite.isGroupInvite, let group = invite.group {
                AvatarView(url: group.faceURL, name: group.displayName, size: 72, square: true)
                Text(group.displayName).font(.title3.weight(.semibold))
                Text("群成员 \(group.memberCount) 人").font(.footnote).foregroundStyle(.secondary)
                if !group.notification.isEmpty {
                    Text(group.notification)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            } else {
                Image(systemName: "questionmark.circle")
                    .font(.system(size: 48, weight: .light))
                    .foregroundStyle(.tertiary)
                Text("无法识别的邀请").font(.headline)
            }

            if invite.approvalRequired {
                Text(invite.isGroupInvite ? "加入需要管理员审核" : "对方需要验证你的好友申请")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    @ViewBuilder
    private func actionArea(_ invite: ResolvedInvite) -> some View {
        if doneText != nil {
            Button("完成") { finish() }
                .buttonStyle(.borderedProminent)
                .frame(maxWidth: .infinity)
        } else if !invite.isUsable() {
            EmptyView()
        } else if invite.isFriendInvite {
            switch relation {
            case .selfUser:
                QRBanner(text: "这是你自己的邀请二维码，把它发给朋友吧。", level: .info)
            case .friend:
                QRBanner(text: "你们已经是好友了。", level: .info)
            case .pending:
                QRBanner(text: "已有待处理的好友申请，请等待对方处理。", level: .warning)
            case .none:
                Button {
                    Task { await acceptFriend() }
                } label: {
                    Label("添加好友", systemImage: "person.badge.plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy)
            default:
                EmptyView()
            }
        } else if invite.isGroupInvite {
            switch relation {
            case .member:
                QRBanner(text: "你已经在这个群里了。", level: .info)
            case .none:
                Button {
                    Task { await acceptGroup() }
                } label: {
                    Label(invite.approvalRequired ? "申请加入群聊" : "加入群聊", systemImage: "person.3.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(busy)
            default:
                EmptyView()
            }
        }
    }

    // MARK: - 动作

    private func load() async {
        loading = resolved == nil
        defer { loading = false }
        do {
            let invite = try await service.resolve(tokenOrURL)
            resolved = invite
            error = nil
            if let user = invite.user, invite.isFriendInvite {
                relation = await service.friendRelation(user.userID)
            } else if let group = invite.group, invite.isGroupInvite {
                relation = await service.groupRelation(group.groupID)
            }
        } catch {
            self.error = InviteService.describe(error)
        }
    }

    private func acceptFriend() async {
        busy = true
        defer { busy = false }
        do {
            let result = try await service.acceptFriend(tokenOrURL)
            let text = result.needApproval || result.status == "pending_approval"
                ? "好友申请已发送，等待对方通过"
                : "已添加为好友"
            doneText = text
            env.toast = text
            onFinished?(text)
        } catch {
            if error.asAimError.code == 1304 {
                doneText = "你们已经是好友"
            }
            self.error = InviteService.describe(error)
        }
    }

    private func acceptGroup() async {
        busy = true
        defer { busy = false }
        do {
            let result = try await service.acceptGroup(tokenOrURL)
            let pending = result.needApproval || result.status == "pending_approval"
            let text = pending ? "已提交入群申请，等待管理员审核" : "已加入群聊"
            doneText = text
            env.toast = text
            onFinished?(text)
        } catch {
            self.error = InviteService.describe(error)
        }
    }

    private func finish() {
        dismiss()
    }
}
