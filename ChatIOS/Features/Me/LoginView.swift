import AuthenticationServices
import SwiftUI

struct LoginView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var auth: AuthRepository
    @EnvironmentObject private var settings: AppSettings

    @State private var showDebugLogin = false
    @State private var tokenInput = ""
    @State private var userIDInput = ""
    @State private var nicknameInput = ""
    @State private var busy = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    header

                    if let note = auth.backend.availabilityNote {
                        SDKUnavailableNotice(note: note)
                    }

                    if let error = auth.errorMessage {
                        ErrorBanner(message: error, onDismiss: { auth.errorMessage = nil })
                    }

                    loginActions

                    if !auth.savedAccounts.isEmpty {
                        savedAccounts
                    }

                    footer
                }
                .padding(.vertical, 24)
            }
            .background(Color(.systemGroupedBackground))
            .navigationBarHidden(true)
            .overlay {
                if auth.phase == .connecting || busy {
                    LoadingOverlay(text: "正在登录…")
                }
            }
        }
    }

    private var header: some View {
        VStack(spacing: 10) {
            Image(systemName: "bubble.left.and.bubble.right.fill")
                .font(.system(size: 54))
                .foregroundStyle(.white)
                .frame(width: 92, height: 92)
                .background(
                    LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.65)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous)
                )
            Text("AIM")
                .font(.system(size: 28, weight: .bold, design: .rounded))
            Text("安全、实时的即时通讯")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 24)
    }

    private var loginActions: some View {
        VStack(spacing: 12) {
            Button {
                Task { await auth.signInWithAccountCenter(anchor: { Self.keyWindow ?? ASPresentationAnchor() }) }
            } label: {
                HStack {
                    Image(systemName: "person.badge.key.fill")
                    Text("使用 AIM 账户登录")
                        .fontWeight(.semibold)
                    Spacer()
                    Image(systemName: "arrow.right")
                }
                .padding(.horizontal, 16)
                .frame(height: 50)
            }
            .buttonStyle(.borderedProminent)
            .disabled(auth.phase == .connecting)

            Text("登录由账户中心统一认证，AIM Server 负责身份映射与 IM 凭证签发。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            #if DEBUG
            Button {
                showDebugLogin = true
            } label: {
                Label("开发调试登录", systemImage: "hammer.fill")
                    .font(.footnote)
            }
            .padding(.top, 4)
            #endif
        }
        .padding(.horizontal, 20)
        .sheet(isPresented: $showDebugLogin) {
            debugLoginSheet
        }
    }

    private var savedAccounts: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("本机已登录账号")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 28)

            VStack(spacing: 0) {
                ForEach(auth.savedAccounts) { account in
                    Button {
                        Task { await auth.switchTo(userID: account.userID) }
                    } label: {
                        HStack(spacing: 12) {
                            AvatarView(url: account.faceURL, name: account.nickname.isEmpty ? account.userID : account.nickname, size: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(account.nickname.isEmpty ? account.userID : account.nickname)
                                    .foregroundStyle(.primary)
                                Text(account.userID)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let last = auth.session?.userID, last == account.userID {
                                Text("当前")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    }

                    if account.id != auth.savedAccounts.last?.id {
                        Divider().padding(.leading, 62)
                    }
                }
            }
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal, 20)
        }
    }

    private var footer: some View {
        VStack(spacing: 6) {
            if settings.isCustomServer {
                Label(settings.server.apiBaseURL, systemImage: "server.rack")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Text("版本 \(AppConfig.versionDisplay)")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.top, 8)
    }

    private var debugLoginSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("userID（例如 demo1）", text: $userIDInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("昵称（可选）", text: $nicknameInput)
                    Button("通过 Token Broker 登录") {
                        Task {
                            busy = true
                            defer { busy = false }
                            await auth.signInWithBroker(userID: userIDInput, nickname: nicknameInput)
                            if auth.phase == .signedIn { showDebugLogin = false }
                        }
                    }
                    .disabled(userIDInput.trimmingCharacters(in: .whitespaces).isEmpty)
                } header: {
                    Text("Token Broker（本地开发）")
                } footer: {
                    Text("调用 \(settings.server.apiBaseURL)/api/login 获取 AIM Token。仅 Debug 包可用。")
                }

                Section {
                    TextEditor(text: $tokenInput)
                        .frame(minHeight: 110)
                        .font(.system(.caption, design: .monospaced))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("使用该 Token 登录") {
                        Task {
                            busy = true
                            defer { busy = false }
                            await auth.signInWithToken(tokenInput)
                            if auth.phase == .signedIn { showDebugLogin = false }
                        }
                    }
                    .disabled(tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } header: {
                    Text("直接粘贴 AIM Token")
                } footer: {
                    Text("Token 里的 userID 会作为登录身份，不做任何本地改写。")
                }

                Section {
                    NavigationLink("服务器设置") {
                        ServerSettingsView()
                    }
                }
            }
            .navigationTitle("调试登录")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { showDebugLogin = false }
                }
            }
        }
    }

    static var keyWindow: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
    }
}
