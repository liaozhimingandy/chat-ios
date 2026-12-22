import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

/// 二维码渲染。
///
/// 与 Android 端 `QRCodeGenerator` 对齐：纠错级别 H（被遮挡/印刷模糊时更容易扫出来）、
/// UTF-8 编码、4 模块静区、白底黑码。尺寸以像素为单位，供展示与保存共用。
enum QRCodeRenderer {
    static func image(for text: String, side: CGFloat = 720) -> UIImage? {
        guard !text.isEmpty else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "H"
        guard let output = filter.outputImage else { return nil }

        let context = CIContext()
        guard let core = context.createCGImage(output, from: output.extent) else { return nil }

        // 静区：二维码规范要求四周留 4 个模块宽度，否则不少扫码器会识别失败。
        let modules = CGFloat(core.width)
        let quietZone: CGFloat = 4
        let totalModules = modules + quietZone * 2
        let scale = side / totalModules
        let sideLength = max(side, totalModules)

        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: sideLength, height: sideLength), format: format)
        return renderer.image { ctx in
            ctx.cgContext.interpolationQuality = .none
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: sideLength, height: sideLength))
            let rect = CGRect(x: quietZone * scale, y: quietZone * scale, width: modules * scale, height: modules * scale)
            UIImage(cgImage: core).draw(in: rect)
        }
    }
}

/// 保存图片到系统相册（权限描述见 Info.plist 的 `NSPhotoLibraryAddUsageDescription`）。
///
/// 用 target/selector 方式拿真实结果，而不是“点了就当成功”：用户在系统弹窗里拒绝相册权限时
/// 会走到 `error != nil`，界面就能如实提示失败。
final class PhotoSaver: NSObject {
    static let shared = PhotoSaver()

    private var completion: ((Bool) -> Void)?

    static func save(_ image: UIImage, completion: @escaping (Bool) -> Void) {
        shared.save(image, completion: completion)
    }

    private func save(_ image: UIImage, completion: @escaping (Bool) -> Void) {
        self.completion = completion
        UIImageWriteToSavedPhotosAlbum(image, self,
                                       #selector(saved(_:didFinishSavingWithError:contextInfo:)),
                                       nil)
    }

    @objc private func saved(_ image: UIImage,
                             didFinishSavingWithError error: Error?,
                             contextInfo: UnsafeRawPointer) {
        let ok = (error == nil)
        let callback = completion
        completion = nil
        callback?(ok)
    }
}
