import SwiftUI
import UIKit

/// 二维码名片：把「头像 + 昵称 + 编号 + 二维码 + 说明文字」画成一整张图。
///
/// 页面展示和「保存到相册 / 分享」用的是同一张 UIImage，
/// 避免出现「看到的是一张卡，存下来只有一个裸二维码」。
enum QRNameCardRenderer {
    static let cardWidth: CGFloat = 720
    private static let padding: CGFloat = 56
    private static let avatarSide: CGFloat = 128
    private static let qrSide: CGFloat = 440
    private static let corner: CGFloat = 40

    private static let ink = UIColor(red: 0.07, green: 0.07, blue: 0.08, alpha: 1)
    private static let sub = UIColor(red: 0.54, green: 0.54, blue: 0.56, alpha: 1)
    private static let brand = UIColor(red: 0.71, green: 0.71, blue: 0.73, alpha: 1)
    private static let avatarBG = UIColor(red: 0.91, green: 0.93, blue: 0.96, alpha: 1)
    private static let avatarFG = UIColor(red: 0.23, green: 0.43, blue: 0.65, alpha: 1)

    /// - Parameters:
    ///   - qr: 已经生成好的二维码图（白底黑码）。
    ///   - showAvatar: 群名片等场景可关掉头像区。
    static func render(qr: UIImage,
                       title: String,
                       subtitle: String,
                       footer: String,
                       avatar: UIImage? = nil,
                       brand brandText: String = "AIM",
                       showAvatar: Bool = true) -> UIImage {
        let header: CGFloat = showAvatar ? avatarSide : 0
        let qrTop = padding + header + (showAvatar ? 48 : 8)
        let footerTop = qrTop + qrSide + 48
        let height = footerTop + 40 + 44
        let size = CGSize(width: cardWidth, height: height)

        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            let card = UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: corner)
            UIColor.white.setFill()
            card.fill()

            if showAvatar {
                // addClip 会影响整个上下文，必须 save/restore，否则后面的二维码会被裁成圆形
                cg.saveGState()
                drawAvatar(cg: cg, avatar: avatar, title: title,
                           rect: CGRect(x: padding, y: padding, width: avatarSide, height: avatarSide))
                cg.restoreGState()
                let left = padding + avatarSide + 28
                drawText(title, at: CGPoint(x: left, y: padding + 22),
                         width: cardWidth - padding - left, font: .systemFont(ofSize: 44, weight: .bold), color: ink)
                if !subtitle.isEmpty {
                    drawText(subtitle, at: CGPoint(x: left, y: padding + 84),
                             width: cardWidth - padding - left, font: .systemFont(ofSize: 26), color: sub)
                }
            } else {
                drawText(title, at: CGPoint(x: padding, y: padding + 8),
                         width: cardWidth - padding * 2, font: .systemFont(ofSize: 40, weight: .bold), color: ink)
                if !subtitle.isEmpty {
                    drawText(subtitle, at: CGPoint(x: padding, y: padding + 62),
                             width: cardWidth - padding * 2, font: .systemFont(ofSize: 26), color: sub)
                }
            }

            // 二维码本体：保持白底、居中，保证任何主题下都可扫
            let qrRect = CGRect(x: (cardWidth - qrSide) / 2, y: qrTop, width: qrSide, height: qrSide)
            UIColor.white.setFill()
            cg.fill(qrRect)
            qr.draw(in: qrRect)

            let footerStyle = NSMutableParagraphStyle()
            footerStyle.alignment = .center
            (footer as NSString).draw(in: CGRect(x: padding, y: footerTop, width: cardWidth - padding * 2, height: 40),
                                      withAttributes: [.font: UIFont.systemFont(ofSize: 26),
                                                       .foregroundColor: sub,
                                                       .paragraphStyle: footerStyle])

            let brandStyle = NSMutableParagraphStyle()
            brandStyle.alignment = .right
            (brandText as NSString).draw(in: CGRect(x: padding, y: height - 54, width: cardWidth - padding * 2, height: 32),
                                         withAttributes: [.font: UIFont.systemFont(ofSize: 22, weight: .bold),
                                                          .foregroundColor: brand,
                                                          .paragraphStyle: brandStyle])
        }
    }

    private static func drawAvatar(cg: CGContext, avatar: UIImage?, title: String, rect: CGRect) {
        let path = UIBezierPath(ovalIn: rect)
        path.addClip()
        if let avatar {
            // centerCrop，保证头像不变形
            let ratio = avatar.size.width / max(avatar.size.height, 1)
            var drawRect = rect
            if ratio > 1 {
                let w = rect.height * ratio
                drawRect = CGRect(x: rect.midX - w / 2, y: rect.minY, width: w, height: rect.height)
            } else {
                let h = rect.width / max(ratio, 0.0001)
                drawRect = CGRect(x: rect.minX, y: rect.midY - h / 2, width: rect.width, height: h)
            }
            avatar.draw(in: drawRect)
        } else {
            avatarBG.setFill()
            cg.fill(rect)
            let ch = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1))
            let text = ch.isEmpty ? "A" : ch
            let font = UIFont.systemFont(ofSize: 52, weight: .bold)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: avatarFG]
            let textSize = (text as NSString).size(withAttributes: attrs)
            (text as NSString).draw(at: CGPoint(x: rect.midX - textSize.width / 2,
                                               y: rect.midY - textSize.height / 2),
                                    withAttributes: attrs)
        }
    }

    private static func drawText(_ text: String, at origin: CGPoint, width: CGFloat,
                                 font: UIFont, color: UIColor) {
        guard !text.isEmpty else { return }
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byTruncatingTail
        (text as NSString).draw(in: CGRect(x: origin.x, y: origin.y, width: width, height: font.lineHeight + 6),
                                withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: para])
    }
}

/// 名片视图：展示与保存共用同一张 UIImage；头像异步加载后重绘一次。
struct QRNameCardView: View {
    let qr: UIImage?
    let title: String
    let subtitle: String
    let footer: String
    let avatarURL: String
    /// 生成后的整张名片，父视图拿它去保存/分享
    @Binding var card: UIImage?
    var showAvatar: Bool = true

    @State private var avatar: UIImage?

    var body: some View {
        Group {
            if let card {
                Image(uiImage: card)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
            } else {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Color.white)
                    .aspectRatio(0.86, contentMode: .fit)
                    .overlay(ProgressView())
                    .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
            }
        }
        .task(id: "\(title)|\(subtitle)|\(footer)|\(avatarURL)|\(qr?.hashValue ?? 0)") {
            await loadAvatarIfNeeded()
            rebuild()
        }
    }

    private func loadAvatarIfNeeded() async {
        // 头像也要走 AIM 私有 CA 信任链，否则自签域名下名片里永远没有头像；
        // URL 先做旧数据归一化（历史数据可能存的是内网地址）。
        guard avatar == nil, let url = AimMediaUrl.url(avatarURL), !avatarURL.isEmpty else { return }
        if let image = await AimImageStore.shared.image(for: url) {
            avatar = image
        }
    }

    private func rebuild() {
        guard let qr else {
            card = nil
            return
        }
        card = QRNameCardRenderer.render(qr: qr, title: title, subtitle: subtitle,
                                         footer: footer, avatar: avatar, showAvatar: showAvatar)
    }
}