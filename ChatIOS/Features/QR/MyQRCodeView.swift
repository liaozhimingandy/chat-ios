import SwiftUI
import UIKit

/// 「我的二维码」：SDK 好友邀请码。
///
/// 二维码内容不是 `aim://user/<id>`，而是 SDK 生成的邀请短链
/// `https://im.alsoapp.com/invite/<token>/`：扫描方拿到的是带有效期与次数限制的邀请，
/// 由 `im.resolveInvite` 决定能不能加、要不要审核。
struct MyQRCodeView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var auth: AuthRepository
    @Environment(\.dismiss) private var dismiss

    let userID: String
    let name: String
    let faceURL: String

    @State private var invite: QrInvite?
    @State private var image: UIImage?
    @State private var loading = true
    @State private var busy = false
    @State private var error: String?
    @State private var confirmRefresh = false

    private var service: InviteService {
        InviteService(backend: auth.backend, userID: userID)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    header
                    if let invite {
                        QRCodeCard(image: image,
                                   footer: "扫码后即可向我发送好友申请")
                        InviteInfoList(invite: invite)
                        if !invite.isUsable() {
                            QRBanner(text: "当前二维码已失效（过期、被撤销或次数用完），请刷新后重新展示。",
                                     level: .warning)
                        }
                        QRShareActions(image: image, link: invite.inviteURL) { env.toast = $0 }
                        Button {
                            confirmRefresh = true
                        } label: {
                            Label("刷新二维码", systemImage: "arrow.clockwise")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(busy)
                    } else if loading {
                        ProgressView("正在生成邀请…").padding(.top, 40)
                    }

                    if let error {
                        QRBanner(text: error, level: .error,
                                 action: ("重试", { Task { await load(force: true) } }))
                    }

                    Text("对方用 AIM「扫一扫」，或直接打开邀请链接即可加你为好友。有效期与使用次数由服务端控制，刷新会让旧二维码立即失效。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(16)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("我的二维码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .overlay { if busy { LoadingOverlay(text: "正在生成…") } }
            .task { await load() }
            .confirmationDialog("刷新后当前二维码立即失效，已分享出去的二维码将无法再被扫描添加。",
                                isPresented: $confirmRefresh,
                                titleVisibility: .visible) {
                Button("刷新二维码", role: .destructive) { Task { await refresh() } }
                Button("取消", role: .cancel) {}
            }
        }
    }

    private var header: some View {
        VStack(spacing: 8) {
            AvatarView(url: faceURL, name: name, size: 64)
            Text(name.isEmpty ? userID : name).font(.headline)
            Text(userID).font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
    }

    private func load(force: Bool = false) async {
        loading = invite == nil
        defer { loading = false }
        if !force, let cached = service.cachedFriendInvite() {
            apply(cached)
            return
        }
        do {
            let created = try await service.createFriendInvite()
            apply(created)
            error = nil
        } catch {
            self.error = InviteService.describe(error)
        }
    }

    private func refresh() async {
        busy = true
        defer { busy = false }
        do {
            let created = try await service.refreshFriendInvite()
            apply(created)
            error = nil
            env.toast = "已刷新，旧二维码已失效"
        } catch {
            self.error = InviteService.describe(error)
        }
    }

    private func apply(_ invite: QrInvite) {
        self.invite = invite
        self.image = QRCodeRenderer.image(for: invite.inviteURL)
    }
}
