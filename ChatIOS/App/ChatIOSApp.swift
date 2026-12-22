import SwiftUI

@main
struct ChatIOSApp: App {
    @StateObject private var environment = AppEnvironment()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(environment)
                .environmentObject(environment.settings)
                .environmentObject(environment.auth)
                .environmentObject(environment.events)
                .environmentObject(environment.callManager)
                .environmentObject(environment.callHistory)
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
