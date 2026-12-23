import AVFoundation
import Photos
import SwiftUI
import UIKit
import UserNotifications

// MARK: - 帮助与反馈

/// 对应 Android「设置 → 支持 → 帮助与反馈」：常见问题 + 反馈渠道。
struct HelpView: View {
    @EnvironmentObject private var env: AppEnvironment

    private static let feedbackEmail = "support@alsoapp.com"

    private struct FAQ: Identifiable {
        let id = UUID()
        let question: String
        let answer: String
    }

    private let items: [FAQ] = [
        FAQ(question: "收不到新消息提醒",
            answer: "先在「我的 → 通知」确认「接收消息通知」已开启，再到系统设置里确认通知权限已允许。iOS 的后台离线推送依赖服务端 APNs 通道，当前版本在进程存活时使用本地通知。"),
        FAQ(question: "语音通话没有声音",
            answer: "检查是否处于静音、或听筒模式；通话中可点「扬声器」切换外放。若提示“媒体连接失败”，通常是网络或 LiveKit 房间未连通，重试即可。"),
        FAQ(question: "扫码加好友没有反应",
            answer: "邀请类二维码有有效期与使用次数限制，过期后需要对方重新生成；若提示已被撤销，请联系对方。"),
        FAQ(question: "换手机后聊天记录还在吗",
            answer: "聊天记录保存在本机与账号数据目录内，不支持跨设备迁移。登录设备里可以把旧设备下线。"),
        FAQ(question: "如何彻底退出登录",
            answer: "「我的 → 登录设备管理」可以对单台设备下线；「退出登录」只清当前设备的本机会话，聊天记录保留在本机。")
    ]

    var body: some View {
        List {
            Section("常见问题") {
                ForEach(items) { item in
                    DisclosureGroup {
                        Text(item.answer)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, 4)
                    } label: {
                        Text(item.question)
                    }
                }
            }

            Section {
                HStack {
                    Text("反馈邮箱")
                    Spacer()
                    Text(Self.feedbackEmail).foregroundStyle(.secondary)
                }
                Button {
                    UIPasteboard.general.string = Self.feedbackEmail
                    env.toast = "邮箱已复制"
                } label: {
                    Label("复制邮箱", systemImage: "doc.on.doc")
                }
                Button {
                    if let url = URL(string: "mailto:\(Self.feedbackEmail)?subject=AIM%20iOS%20反馈") {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    Label("发邮件", systemImage: "envelope")
                }
            } header: {
                Text("意见反馈")
            } footer: {
                Text("反馈时请附上版本号与问题复现步骤，便于定位。")
            }
        }
        .navigationTitle("帮助与反馈")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 权限管理

/// 对应 Android「设置 → 隐私 → 权限管理」：把 App 需要的系统权限聚在一处，可直接跳系统设置。
struct PermissionSettingsView: View {
    @EnvironmentObject private var env: AppEnvironment

    @State private var camera = "未知"
    @State private var microphone = "未知"
    @State private var photos = "未知"
    @State private var notifications = "未知"

    var body: some View {
        List {
            Section {
                row(title: "相机", detail: camera, icon: "camera.fill")
                row(title: "麦克风", detail: microphone, icon: "mic.fill")
                row(title: "相册", detail: photos, icon: "photo.on.rectangle")
                row(title: "通知", detail: notifications, icon: "bell.badge.fill")
            } header: {
                Text("应用权限")
            } footer: {
                Text("相机用于拍照与扫码，麦克风用于语音消息和通话，相册用于发送图片，通知用于新消息提醒。系统不允许 App 直接修改权限，需要到系统设置里调整。")
            }

            Section {
                Button {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    Label("打开系统设置", systemImage: "gear")
                }
            }
        }
        .navigationTitle("权限管理")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refresh() }
        .onAppear { Task { await refresh() } }
    }

    private func row(title: String, detail: String, icon: String) -> some View {
        HStack {
            Label(title, systemImage: icon)
            Spacer()
            Text(detail)
                .foregroundStyle(detail == "已允许" ? .green : .secondary)
        }
    }

    private func refresh() async {
        camera = Self.text(AVCaptureDevice.authorizationStatus(for: .video))
        microphone = Self.text(AVCaptureDevice.authorizationStatus(for: .audio))
        let photoStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        switch photoStatus {
        case .authorized, .limited: photos = "已允许"
        case .denied: photos = "已拒绝"
        case .restricted: photos = "受限制"
        case .notDetermined: photos = "未决定"
        @unknown default: photos = "未知"
        }
        let notificationSettings = await UNUserNotificationCenter.current().notificationSettings()
        switch notificationSettings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: notifications = "已允许"
        case .denied: notifications = "已拒绝"
        case .notDetermined: notifications = "未决定"
        @unknown default: notifications = "未知"
        }
    }

    private static func text(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "已允许"
        case .denied: return "已拒绝"
        case .restricted: return "受限制"
        case .notDetermined: return "未决定"
        @unknown default: return "未知"
        }
    }
}

// MARK: - 用户协议 / 隐私政策

struct LegalDocumentView: View {
    let title: String
    let sections: [LegalSection]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(sections.indices, id: \.self) { index in
                    let section = sections[index]
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(index + 1). \(section.title)")
                            .font(.headline)
                        Text(section.body)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text("最后更新：\(AppConfig.versionDisplay)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 8)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct TermsView: View {
    var body: some View { LegalDocumentView(title: "用户协议", sections: LegalTexts.userAgreement) }
}

struct PrivacyPolicyView: View {
    var body: some View { LegalDocumentView(title: "隐私政策", sections: LegalTexts.privacyPolicy) }
}
