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

/// 聊天背景（与 Android 的三个预设一致）。
enum ChatBackground: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "默认"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }

    /// 需要显式底色时用它；`system` 交给系统背景。
    var color: Color? {
        switch self {
        case .system: return nil
        case .light: return Color(red: 0.94, green: 0.94, blue: 0.96)
        case .dark: return Color(red: 0.11, green: 0.11, blue: 0.12)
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

    /// 聊天字号倍率（0.85～1.30）。关怀模式开启时统一按 1.30 生效。
    @Published var fontScale: Double {
        didSet { defaults.set(fontScale, forKey: Keys.fontScale) }
    }
    /// 关怀模式：放大字号到 130%，与 Android「通用 → 显示 → 关怀模式」对应。
    @Published var careMode: Bool {
        didSet { defaults.set(careMode, forKey: Keys.careMode) }
    }
    /// 听筒模式：语音消息默认走听筒播放。
    @Published var earpieceMode: Bool {
        didSet { defaults.set(earpieceMode, forKey: Keys.earpieceMode) }
    }
    /// 允许打开明文 HTTP 网页（默认关闭）。
    @Published var allowCleartextWeb: Bool {
        didSet { defaults.set(allowCleartextWeb, forKey: Keys.allowCleartext) }
    }
    @Published var chatBackground: ChatBackground {
        didSet { defaults.set(chatBackground.rawValue, forKey: Keys.chatBackground) }
    }
    /// 发现页被隐藏的入口 key（对应 Android「发现页管理」）。
    @Published var hiddenDiscoveryItems: [String] {
        didSet { defaults.set(hiddenDiscoveryItems, forKey: Keys.hiddenDiscovery) }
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
        static let fontScale = "settings.display.fontScale"
        static let careMode = "settings.display.careMode"
        static let earpieceMode = "settings.chat.earpiece"
        static let allowCleartext = "settings.web.cleartext"
        static let chatBackground = "settings.chat.background"
        static let hiddenDiscovery = "settings.discovery.hidden"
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
        let storedScale = defaults.object(forKey: Keys.fontScale) as? Double ?? 1.0
        fontScale = min(max(storedScale, 0.85), 1.30)
        careMode = defaults.object(forKey: Keys.careMode) as? Bool ?? false
        earpieceMode = defaults.object(forKey: Keys.earpieceMode) as? Bool ?? false
        allowCleartextWeb = defaults.object(forKey: Keys.allowCleartext) as? Bool ?? false
        chatBackground = ChatBackground(rawValue: defaults.string(forKey: Keys.chatBackground) ?? "") ?? .system
        hiddenDiscoveryItems = defaults.stringArray(forKey: Keys.hiddenDiscovery) ?? []
    }

    /// 实际生效的字号倍率：关怀模式优先级最高。
    var effectiveFontScale: Double { careMode ? 1.30 : fontScale }

    /// 把倍率映射成 Dynamic Type 档位，交给系统做整体缩放。
    var dynamicTypeSize: DynamicTypeSize {
        let scale = effectiveFontScale
        switch scale {
        case ..<0.95: return .small
        case ..<1.06: return .large
        case ..<1.14: return .xLarge
        case ..<1.22: return .xxLarge
        case ..<1.29: return .xxxLarge
        default: return .accessibility1
        }
    }

    func isDiscoveryHidden(_ key: String) -> Bool {
        hiddenDiscoveryItems.contains(key)
    }

    func setDiscovery(_ key: String, hidden: Bool) {
        if hidden {
            if !hiddenDiscoveryItems.contains(key) { hiddenDiscoveryItems.append(key) }
        } else {
            hiddenDiscoveryItems.removeAll { $0 == key }
        }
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
