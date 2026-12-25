import XCTest
@testable import ChatIOS
import UIKit

/// 头像裁剪/压缩的纯函数行为：不依赖界面，可在 CI 里直接跑。
final class AvatarCropTests: XCTestCase {
    private func solid(width: CGFloat, height: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        return renderer.image { ctx in
            ctx.cgContext.setFillColor(UIColor.systemRed.cgColor)
            ctx.cgContext.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    func testCropIsSquareAndCappedAt640() {
        // 1200x800：短边 800 是取景框基数，scale=1 时可见区域就是 800，输出压到 640
        let image = solid(width: 1200, height: 800)
        guard let cropped = AvatarCropView.cropped(image: image, side: 300, scale: 1, offset: .zero) else {
            return XCTFail("裁剪结果为空")
        }
        XCTAssertEqual(cropped.size.width, cropped.size.height, accuracy: 0.5)
        XCTAssertEqual(cropped.size.width, 640, accuracy: 0.5)
    }

    func testCropWithZoomProducesSmallerRegion() {
        // 放大 2 倍：可见区域 = 短边/2 = 400，输出 400x400
        let image = solid(width: 1200, height: 800)
        let out = AvatarCropView.cropped(image: image, side: 300, scale: 2, offset: .zero)
        guard let cropped = out else { return XCTFail("裁剪结果为空") }
        XCTAssertEqual(cropped.size.width, 400, accuracy: 0.5)
        XCTAssertEqual(cropped.size.height, 400, accuracy: 0.5)
    }

    func testCropKeepsSmallImageSize() {
        // 小图不放大：200x200 输出 200
        let image = solid(width: 200, height: 200)
        let cropped = AvatarCropView.cropped(image: image, side: 300, scale: 1, offset: .zero)
        XCTAssertEqual(cropped?.size.width ?? 0, 200, accuracy: 0.5)
    }

    func testCropSurvivesOutOfRangeOffset() {
        // 越界平移（超过 clamp 范围）不能崩溃，也不能得到空图
        let image = solid(width: 1200, height: 800)
        let cropped = AvatarCropView.cropped(image: image, side: 300, scale: 1,
                                            offset: CGSize(width: 5000, height: -5000))
        XCTAssertNotNil(cropped)
        XCTAssertGreaterThan(cropped?.size.width ?? 0, 0)
    }

    func testAvatarJPEGDataLimitsLongestSide() {
        let image = solid(width: 2000, height: 1000)
        guard let data = image.avatarJPEGData() else { return XCTFail("压缩失败") }
        XCTAssertFalse(data.isEmpty)
        guard let decoded = UIImage(data: data) else { return XCTFail("解码失败") }
        XCTAssertEqual(max(decoded.size.width, decoded.size.height), 640, accuracy: 1)
        XCTAssertEqual(min(decoded.size.width, decoded.size.height), 320, accuracy: 1)
    }

    func testNormalizedImageIsUpright() {
        let image = solid(width: 400, height: 200)
        let normalized = image.normalizedForCrop()
        XCTAssertEqual(normalized.imageOrientation, .up)
        XCTAssertEqual(normalized.size.width, 400, accuracy: 0.5)
        XCTAssertEqual(normalized.size.height, 200, accuracy: 0.5)
    }
}