import SwiftUI

@main
struct ChatIOSApp: App {
    @StateObject private var environment = AppEnvironment()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // 全局视觉体系：底栏/导航栏的底色、0.5pt 分割线与 12pt 文字统一到 AimTheme
        // （对应 Android 侧 24dp 图标 / 12sp 文字 / 0.7dp 顶线 / 去阴影的底栏规格）。
        AimTheme.configureAppearance()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(environment)
                .environmentObject(environment.settings)
                .environmentObject(environment.auth)
                .environmentObject(environment.events)
                .environmentObject(environment.callManager)
                .environmentObject(environment.callHistory)
                .tint(AimTheme.brandPrimary)
                .preferredColorScheme(environment.settings.appearance.colorScheme)
                .task { await environment.start() }
                .onChange(of: scenePhase) { phase in
                    if phase == .active {
                        Task { await environment.auth.refreshIfNeeded() }
                    }
                }
        }
    }
}
