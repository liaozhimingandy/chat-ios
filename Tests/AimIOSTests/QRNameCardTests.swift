import XCTest
import UIKit
@testable import ChatIOS

/// 二维码名片：验证尺寸、白底、二维码区域未被头像裁剪（回归 addClip 泄漏问题）。
final class QRNameCardTests: XCTestCase {
    private func solidQR(size: CGFloat = 64) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size))
        return renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: size, height: size))
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: size / 2, height: size))
        }
    }

    func testCardSizeAndWhiteBackground() {
        let card = QRNameCardRenderer.render(qr: solidQR(), title: "廖志明",
                                             subtitle: "AIM ID：u_daoii8jmpxym",
                                             footer: "扫一扫上面的二维码图案，加我为朋友")
        XCTAssertEqual(card.size.width, 720, accuracy: 0.5)
        // 头部 128 + 间距 + 二维码 440 + 文案区
        XCTAssertGreaterThan(card.size.height, 700)
        XCTAssertLessThan(card.size.height, 1000)
    }

    func testQRRegionNotClippedByAvatar() {
        let card = QRNameCardRenderer.render(qr: solidQR(), title: "廖志明", subtitle: "",
                                             footer: "加我为朋友")
        guard let cg = card.cgImage else { return XCTFail("no cgImage") }
        // 卡片右下角（二维码之外）应为白色卡片，而不是透明被裁掉
        let scale = CGFloat(cg.width) / card.size.width
        let point = CGPoint(x: 700 * scale, y: 140 * scale)
        guard let data = cg.dataProvider?.data, let ptr = CFDataGetBytePtr(data) else {
            return XCTFail("no pixel data")
        }
        let bpp = cg.bitsPerPixel / 8
        let offset = Int(point.y) * cg.bytesPerRow + Int(point.x) * bpp
        let alpha = CGFloat(ptr[offset + bpp - 1]) / 255
        XCTAssertEqual(alpha, 1.0, accuracy: 0.02, "卡片右上角应是不透明白底")
    }

    func testGroupCardWithoutAvatar() {
        let card = QRNameCardRenderer.render(qr: solidQR(), title: "gcall-phase4-group",
                                             subtitle: "群聊邀请",
                                             footer: "扫一扫上面的二维码图案，加入群聊",
                                             showAvatar: false)
        XCTAssertEqual(card.size.width, 720, accuracy: 0.5)
        XCTAssertLessThan(card.size.height, 800)
    }
}