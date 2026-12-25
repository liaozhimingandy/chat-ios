import SwiftUI
import UIKit

/// 微信式头像预览/裁剪页。
///
/// 视觉参照微信「选择头像后」的页面：整屏黑底、中间圆形取景框、图片可拖动与双指缩放、
/// 右下角白色「使用」按钮、左上角关闭。确认后由 `onConfirm` 拿到裁剪并压缩好的方形 UIImage。
struct AvatarCropView: View {
    let image: UIImage
    var busy: Bool = false
    let onCancel: () -> Void
    let onConfirm: (UIImage) -> Void

    @State private var scale: CGFloat = 1
    @State private var committedScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var committedOffset: CGSize = .zero

    var body: some View {
        GeometryReader { proxy in
            let side = min(min(proxy.size.width, proxy.size.height) - 40, 360)
            VStack(spacing: 0) {
                HStack {
                    Button(action: onCancel) {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                    }
                    .disabled(busy)
                    Spacer()
                }
                .padding(.horizontal, 8)

                Spacer(minLength: 0)

                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: side, height: side)
                    .scaleEffect(scale)
                    .offset(offset)
                    .frame(width: side, height: side)
                    .clipShape(Circle())
                    .contentShape(Circle())
                    .gesture(
                        SimultaneousGesture(
                            MagnificationGesture()
                                .onChanged { value in
                                    scale = min(max(committedScale * value, 1), 6)
                                    offset = clamped(offset, scale: scale, side: side)
                                }
                                .onEnded { _ in
                                    committedScale = scale
                                    offset = clamped(offset, scale: scale, side: side)
                                    committedOffset = offset
                                },
                            DragGesture()
                                .onChanged { value in
                                    let raw = CGSize(
                                        width: committedOffset.width + value.translation.width,
                                        height: committedOffset.height + value.translation.height
                                    )
                                    offset = clamped(raw, scale: scale, side: side)
                                }
                                .onEnded { _ in
                                    committedOffset = offset
                                }
                        )
                    )
                    .onTapGesture(count: 2) {
                        scale = 1
                        committedScale = 1
                        offset = .zero
                        committedOffset = .zero
                    }

                Spacer(minLength: 0)

                HStack {
                    Text("拖动或双指缩放调整范围")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.7))
                    Spacer()
                    Button {
                        guard let cropped = Self.cropped(image: image, side: side, scale: scale, offset: offset) else { return }
                        onConfirm(cropped)
                    } label: {
                        HStack(spacing: 8) {
                            if busy {
                                ProgressView().tint(.black).scaleEffect(0.8)
                            }
                            Text(busy ? "上传中" : "使用")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.black)
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 9)
                        .background(Color.white, in: Capsule())
                    }
                    .disabled(busy)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .statusBarHidden(false)
    }

    /// 限制平移范围，保证圆形取景框内始终有图（等价于「短边填满」）。
    private func clamped(_ raw: CGSize, scale: CGFloat, side: CGFloat) -> CGSize {
        let base = side / min(image.size.width, image.size.height)
        let eff = base * scale
        let maxX = max(0, (image.size.width * eff - side) / 2)
        let maxY = max(0, (image.size.height * eff - side) / 2)
        return CGSize(width: min(max(raw.width, -maxX), maxX),
                      height: min(max(raw.height, -maxY), maxY))
    }

    /// 把圆形取景框内的区域裁成正方形；最大边 640，避免上传原图。
    static func cropped(image: UIImage, side: CGFloat, scale: CGFloat, offset: CGSize) -> UIImage? {
        guard side > 0, image.size.width > 0, image.size.height > 0 else { return nil }
        let base = side / min(image.size.width, image.size.height)
        let eff = base * scale
        guard eff > 0 else { return nil }

        let visible = side / eff
        let left = image.size.width / 2 - (side / 2 + offset.width) / eff
        let top = image.size.height / 2 - (side / 2 + offset.height) / eff
        let rect = CGRect(
            x: min(max(left, 0), max(0, image.size.width - visible)),
            y: min(max(top, 0), max(0, image.size.height - visible)),
            width: min(visible, image.size.width),
            height: min(visible, image.size.height)
        )
        guard rect.width >= 1, rect.height >= 1 else { return nil }

        let target = min(640, rect.width)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: target, height: target))
        return renderer.image { _ in
            let k = target / rect.width
            image.draw(in: CGRect(x: -rect.minX * k,
                                  y: -rect.minY * k,
                                  width: image.size.width * k,
                                  height: image.size.height * k))
        }
    }
}

extension UIImage {
    /// 把 EXIF 方向烘焙进像素，后续裁剪/缩放不会出现旋转错位。
    func normalizedForCrop() -> UIImage {
        guard imageOrientation != .up else { return self }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { _ in draw(in: CGRect(origin: .zero, size: size)) }
    }

    /// 头像统一按 JPEG 压缩，最大边不超过 [maxSide]。
    func avatarJPEGData(maxSide: CGFloat = 640, quality: CGFloat = 0.9) -> Data? {
        let longest = max(size.width, size.height)
        guard longest > 0 else { return nil }
        let ratio = min(1, maxSide / longest)
        let target = CGSize(width: size.width * ratio, height: size.height * ratio)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        let scaled = renderer.image { _ in draw(in: CGRect(origin: .zero, size: target)) }
        return scaled.jpegData(compressionQuality: quality)
    }
}