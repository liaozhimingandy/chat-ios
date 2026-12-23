import SwiftUI

struct RootView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var auth: AuthRepository
    @EnvironmentObject private var calls: CallManager
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        ZStack {
            switch auth.phase {
            case .booting:
                SplashView()
            case .signedIn:
                MainTabView()
                    .transition(.opacity)
            case .signedOut, .connecting:
                LoginView()
                    .transition(.opacity)
            }
        }
        // 应用内浏览器：LinkRouter 发出的打开请求由这里接住（全 App 唯一入口）
        .browserHost()
        // 字号：设置里的「字体大小 / 关怀模式」通过 Dynamic Type 档位整体生效
        .dynamicTypeSize(settings.dynamicTypeSize)
        .animation(.easeInOut(duration: 0.2), value: auth.phase)
        .fullScreenCover(isPresented: callPresented) {
            CallView()
                .environmentObject(env)
                .environmentObject(calls)
        }
        .overlay(alignment: .top) {
            if let toast = env.toast {
                ToastView(text: toast)
                    .padding(.top, 8)
                    .onAppear {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
                            withAnimation { env.toast = nil }
                        }
                    }
            }
        }
    }

    private var callPresented: Binding<Bool> {
        Binding(
            get: {
                switch calls.phase {
                case .incoming, .outgoing, .connected:
                    return auth.phase == .signedIn
                case .ended:
                    return calls.session != nil
                case .idle:
                    return false
                }
            },
            set: { presented in
                if !presented { calls.reset() }
            }
        )
    }
}

struct SplashView: View {
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "bubble.left.and.bubble.right.fill")
                .font(.system(size: 52))
                .foregroundStyle(.tint)
            Text("AIM")
                .font(.system(size: 30, weight: .bold, design: .rounded))
            ProgressView().padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
    }
}

struct ToastView: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.black.opacity(0.78), in: Capsule())
            .transition(.move(edge: .top).combined(with: .opacity))
    }
}

/// 四个主入口：消息 / 通讯录 / 发现 / 我的（与 Android 端一致，不额外新增通话 Tab）。
struct MainTabView: View {
    @EnvironmentObject private var env: AppEnvironment
    @State private var selection: Tab = .messages

    enum Tab: Hashable {
        case messages, contacts, discover, me
    }

    var body: some View {
        TabView(selection: $selection) {
            ConversationsView()
                .tabItem { Label("消息", systemImage: selection == .messages ? "bubble.left.and.bubble.right.fill" : "bubble.left.and.bubble.right") }
                .badge(env.unreadMessages)
                .tag(Tab.messages)

            ContactsView()
                .tabItem { Label("通讯录", systemImage: selection == .contacts ? "person.2.fill" : "person.2") }
                .badge(env.pendingFriendRequests)
                .tag(Tab.contacts)

            DiscoveryView()
                .tabItem { Label("发现", systemImage: "safari") }
                .tag(Tab.discover)

            MeView()
                .tabItem { Label("我的", systemImage: selection == .me ? "person.crop.circle.fill" : "person.crop.circle") }
                .tag(Tab.me)
        }
        .tint(.accentColor)
    }
}
