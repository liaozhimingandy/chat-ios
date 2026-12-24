import SwiftUI
import UIKit

/// AIM 全局视觉体系（与 Android `core/design/theme/AimColor.kt` 一一对应）。
///
/// 设计基线：**浅灰页面背景 + 白色内容区域 + 品牌蓝强调色**。
/// 业务代码只用这里的语义名，不要再散落 `Color(hex)` / 系统色混用；
/// 每个 token 都是动态色，浅色/深色各自取 `AimColor.kt` 里同一组值，
/// 所以 Android 与 iOS 在同一主题下的观感是一致的。
enum AimTheme {

    // MARK: - 语义色（浅色 / 深色）

    /// 页面默认背景（所有一级、二级页面）
    static let pageBackground = Color(light: 0xE9EBEE, dark: 0x0F1114)
    /// 内容区域、列表分组、卡片
    static let contentSurface = Color(light: 0xFFFFFF, dark: 0x17191D)
    /// 次级内容区域（分组标题条、次级面板）
    static let secondarySurface = Color(light: 0xF5F6F7, dark: 0x1E2126)
    /// 输入框底色
    static let inputSurface = Color(light: 0xF3F4F6, dark: 0x23262C)
    /// 品牌蓝、选中状态
    static let brandPrimary = Color(light: 0x027AFF, dark: 0x3D9BFF)
    /// 一级文字
    static let textPrimary = Color(light: 0x202124, dark: 0xE6E8EB)
    /// 次级文字
    static let textSecondary = Color(light: 0x858585, dark: 0x9AA0A6)
    /// 分割线
    static let divider = Color(light: 0xE5E7EB, dark: 0x2A2E34)
    /// 禁用状态
    static let disabled = Color(light: 0xBFC3C9, dark: 0x5F6368)

    // MARK: - 聊天气泡

    /// 自己发送的气泡：固定品牌蓝（深浅主题都用同一个蓝，文字纯白）
    static let chatMine = Color(hex: 0x027AFF)
    /// 对方发送的气泡：浅色纯白 / 深色内容面
    static let chatOther = contentSurface
    /// 对方气泡描边（Android 用 outlineVariant + 0.55 alpha）
    static let chatOtherBorder = divider.opacity(0.55)
    /// 深色气泡内的 @ 提及高亮（暖黄）
    static let mentionHighlight = Color(light: 0xE08A00, dark: 0xFFD54F)

    // MARK: - 特殊固定场景（通话页 / 登录页，固定深色，不随主题切换）

    static let callBackground = Color(hex: 0x0B0F13)
    static let callBackgroundAlt = Color(hex: 0x0E1318)
    static let callSurface = Color(hex: 0x1B2228)
    static let callSuccess = Color(hex: 0x34D399)
    static let callDanger = Color(hex: 0xE53935)
    static let authBackground = Color(hex: 0x0B1220)
    static let authAccent = Color(hex: 0x8AB4FF)

    // MARK: - 全局外观（导航栏 / 底栏）

    /// App 启动时调用一次：把系统控件的底栏、导航栏统一成本主题。
    ///
    /// - 底栏：白/深灰底 + 0.5pt 顶部分割线（对应 Android 的 0.7dp 顶线）、12pt 文字；
    /// - 导航栏：内容面底色 + 品牌蓝的返回箭头。
    static func configureAppearance() {
        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = UIColor(AimTheme.contentSurface)
        tab.shadowColor = UIColor(AimTheme.divider)
        let labelFont = UIFont.systemFont(ofSize: 12, weight: .regular)
        for item in [tab.stackedLayoutAppearance, tab.inlineLayoutAppearance, tab.compactInlineLayoutAppearance] {
            item.normal.titleTextAttributes = [
                .font: labelFont,
                .foregroundColor: UIColor(AimTheme.textSecondary),
            ]
            item.selected.titleTextAttributes = [
                .font: labelFont,
                .foregroundColor: UIColor(AimTheme.brandPrimary),
            ]
            item.normal.iconColor = UIColor(AimTheme.textSecondary)
            item.selected.iconColor = UIColor(AimTheme.brandPrimary)
        }
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab

        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = UIColor(AimTheme.contentSurface)
        nav.shadowColor = UIColor(AimTheme.divider)
        nav.titleTextAttributes = [.foregroundColor: UIColor(AimTheme.textPrimary)]
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor(AimTheme.textPrimary)]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        UINavigationBar.appearance().tintColor = UIColor(AimTheme.brandPrimary)
    }
}

// MARK: - 颜色构造

extension Color {
    /// 从 0xRRGGBB 取色。
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: 1
        )
    }

    /// 浅色/深色成对的动态色。
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light)
        })
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: 1
        )
    }
}

// MARK: - 页面与列表修饰器

extension View {
    /// 页面底色：浅灰（深色为近黑），替代各页面散落的 `systemGroupedBackground`。
    func aimPageBackground() -> some View {
        self.background(AimTheme.pageBackground.ignoresSafeArea())
    }

    /// 列表容器：隐藏系统列表底色，露出页面灰底；行内容由 `.aimCardRow()` 给白色。
    func aimListContainer() -> some View {
        self
            .scrollContentBackground(.hidden)
            .background(AimTheme.pageBackground)
            .listRowSeparatorTint(AimTheme.divider)
    }

    /// 列表行：白色内容面（深色为 #17191D），对应 Android 的 `AimListSurface`。
    func aimCardRow() -> some View {
        self.listRowBackground(AimTheme.contentSurface)
    }

    /// 组内细分割线：0.7pt（对应 Android `AimGroupDivider` 的 0.7dp）。
    func aimDivider() -> some View {
        self.overlay(alignment: .bottom) {
            Rectangle()
                .fill(AimTheme.divider)
                .frame(height: 0.7)
        }
    }
}