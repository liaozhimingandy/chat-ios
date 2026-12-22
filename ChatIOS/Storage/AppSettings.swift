import SwiftUI

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// 全局设置（与账号无关）：服务器地址、外观、通知偏好。
///
/// 服务器地址只在 Debug 包可改；Release 包始终使用 Info.plist 内的生产配置，
/// 避免测试环境地址被带进正式构建。
@MainActor
final class AppSettings: ObservableObject {
    @Published var server: ServerConfig {
        didSet { persistServer() }
    }
    @Published var appearance: AppearanceMode {
        didSet { defaults.set(appearance.rawValue, forKey: Keys.appearance) }
    }
    @Published var notificationsEnabled: Bool {
        didSet { defaults.set(notificationsEnabled, forKey: Keys.notifications) }
    }
    @Published var notificationSound: Bool {
        didSet { defaults.set(notificationSound, forKey: Keys.notificationSound) }
    }
    @Published var notificationPreview: Bool {
        didSet { defaults.set(notificationPreview, forKey: Keys.notificationPreview) }
    }
    @Published var incomingCallRingtone: Bool {
        didSet { defaults.set(incomingCallRingtone, forKey: Keys.incomingCallRingtone) }
    }
    @Published var autoDownloadWifiOnly: Bool {
        didSet { defaults.set(autoDownloadWifiOnly, forKey: Keys.autoDownloadWifi) }
    }

    private let defaults: UserDefaults

    private enum Keys {
        static let appearance = "settings.appearance"
        static let notifications = "settings.notifications.enabled"
        static let notificationSound = "settings.notifications.sound"
        static let notificationPreview = "settings.notifications.preview"
        static let incomingCallRingtone = "settings.call.ringtone"
        static let autoDownloadWifi = "settings.media.wifiOnly"
        static let debugServer = "settings.debug.server"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let fallback = AppConfig.defaultServerConfig
        if let data = defaults.data(forKey: Keys.debugServer),
           let override = try? JSONDecoder().decode(ServerConfig.self, from: data) {
            server = override
        } else {
            server = fallback
        }
        appearance = AppearanceMode(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .system
        notificationsEnabled = defaults.object(forKey: Keys.notifications) as? Bool ?? true
        notificationSound = defaults.object(forKey: Keys.notificationSound) as? Bool ?? true
        notificationPreview = defaults.object(forKey: Keys.notificationPreview) as? Bool ?? true
        incomingCallRingtone = defaults.object(forKey: Keys.incomingCallRingtone) as? Bool ?? true
        autoDownloadWifiOnly = defaults.object(forKey: Keys.autoDownloadWifi) as? Bool ?? true
    }

    private func persistServer() {
        #if DEBUG
        if let data = try? JSONEncoder().encode(server) {
            defaults.set(data, forKey: Keys.debugServer)
        }
        #endif
    }

    func resetServerToDefault() {
        server = AppConfig.defaultServerConfig
        #if DEBUG
        defaults.removeObject(forKey: Keys.debugServer)
        #endif
    }

    var isCustomServer: Bool {
        server != AppConfig.defaultServerConfig
    }
}
