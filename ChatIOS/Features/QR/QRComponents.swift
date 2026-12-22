import SwiftUI
import UIKit

/// 白底黑码的二维码卡片。`image` 由调用方生成并缓存，避免每次视图更新都重算。
struct QRCodeCard: View {
    let image: UIImage?
    var footer: String?

    var body: some View {
        VStack(spacing: 12) {
            if let image {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 240, height: 240)
                    .accessibilityLabel("二维码")
            } else {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.secondarySystemBackground))
                    .frame(width: 240, height: 240)
                    .overlay(ProgressView())
            }
            if let footer, !footer.isEmpty {
                Text(footer)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(18)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.black.opacity(0.06))
        )
    }
}

/// 邀请页上的状态提示条。
struct QRBanner: View {
    enum Level {
        case info, warning, error, success
    }

    let text: String
    var level: Level = .info
    var action: (title: String, run: () -> Void)?

    private var tint: Color {
        switch level {
        case .info: return .accentColor
        case .warning: return .orange
        case .error: return .red
        case .success: return .green
        }
    }

    private var icon: String {
        switch level {
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        case .success: return "checkmark.circle.fill"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(tint)
            Text(text)
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let action {
                Button(action.title, action: action.run)
                    .font(.footnote.weight(.semibold))
            }
        }
        .padding(12)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

/// 邀请的只读信息行（有效期 / 次数 / 审核 / 状态）。
struct InviteInfoList: View {
    let invite: QrInvite

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            row("状态", invite.statusLabel(), tint: invite.isUsable() ? .green : .red)
            row("有效期", invite.expiryStatusLabel())
            row("已使用", invite.usageLabel())
            row("加入方式", invite.approvalLabel())
        }
        .font(.subheadline)
    }

    private func row(_ label: String, _ value: String, tint: Color = .secondary) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .foregroundStyle(tint)
                .multilineTextAlignment(.trailing)
        }
    }
}

/// 二维码下方的操作按钮（保存到相册 / 分享图片 / 复制链接）。
struct QRShareActions: View {
    let image: UIImage?
    let link: String
    var onToast: (String) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button {
                guard let image else { return }
                PhotoSaver.save(image) { ok in
                    onToast(ok ? "二维码已保存到相册" : "保存失败，请检查相册权限")
                }
            } label: {
                actionLabel("保存到相册", icon: "square.and.arrow.down")
            }
            .disabled(image == nil)

            if let image {
                ShareLink(item: Image(uiImage: image),
                          preview: SharePreview("AIM 邀请二维码", image: Image(uiImage: image))) {
                    actionLabel("分享图片", icon: "square.and.arrow.up")
                }
            }

            Button {
                UIPasteboard.general.string = link
                onToast("邀请链接已复制")
            } label: {
                actionLabel("复制链接", icon: "link")
            }
            .disabled(link.isEmpty)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private func actionLabel(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.footnote)
            .frame(maxWidth: .infinity)
    }
}
