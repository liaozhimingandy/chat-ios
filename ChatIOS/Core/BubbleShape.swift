import SwiftUI

/// 消息气泡外形：大圆角矩形 + 上沿一个 iMessage 式的小尾巴。
///
/// 这是 Android `core/design/components/LineBubbleShape.kt` 的逐点移植，
/// 参数与贝塞尔控制点完全一致，因此两端在同一屏幕密度下的尖角形态是同一个：
/// - 尾巴位置：自己消息在右上角，对方消息镜像到左上角（尖角在上面）；
/// - 尾巴形状：两段三次贝塞尔收成一个小尖，外侧微凸、内侧内凹，
///   从气泡边沿顺出去形成柔和弧线，而不是硬三角或长条旗子；
/// - 尾巴与气泡是同一条连续轮廓，没有拼接缝；纯几何 SwiftUI `Shape`，
///   文字/语音/文件/引用等所有气泡类型共用，深浅色都适用。
struct AimBubbleShape: Shape {

    /// true = 自己发的消息（尾巴在右上），false = 对方消息（尾巴在左上）。
    let isMine: Bool
    /// 除尾巴侧之外的圆角。
    var cornerRadius: CGFloat = 16
    /// 尾巴伸出气泡主体的长度（同时作为该侧留白）。
    var tailWidth: CGFloat = 10
    /// 尾巴根部沿侧边的高度。
    var tailHeight: CGFloat = 14

    func path(in rect: CGRect) -> Path {
        let tailW = tailWidth
        let bodyW = max(rect.width - tailW, 1)
        let corner = min(cornerRadius, min(bodyW, rect.height) / 2)
        let bottom = rect.height

        // iMessage 的做法：顶部圆角完整保留，圆角转完正好落在侧边时，
        // 轮廓不停在侧边上，而是再向外下方甩出一个很小的尖，紧接着内凹收回侧边。
        let tipDepth = max(tailHeight * 0.28, 1.5)
        let joinDepth = min(tipDepth * 2.9, rect.height * 0.5)

        // 统一按「尾巴在左上」的坐标系描点，自己发的消息再水平镜像到右侧，
        // 保证两侧曲线完全对称。
        func x(_ logical: CGFloat) -> CGFloat { isMine ? rect.width - logical : logical }

        var path = Path()
        // 上边
        path.move(to: CGPoint(x: x(tailW + corner), y: 0))
        path.addLine(to: CGPoint(x: x(tailW + bodyW - corner), y: 0))
        // 右上角（保留完整圆角）
        path.addQuadCurve(to: CGPoint(x: x(tailW + bodyW), y: corner),
                          control: CGPoint(x: x(tailW + bodyW), y: 0))
        // 右侧下行
        path.addLine(to: CGPoint(x: x(tailW + bodyW), y: bottom - corner))
        // 右下角
        path.addQuadCurve(to: CGPoint(x: x(tailW + bodyW - corner), y: bottom),
                          control: CGPoint(x: x(tailW + bodyW), y: bottom))
        // 下边
        path.addLine(to: CGPoint(x: x(tailW + corner), y: bottom))
        // 左下角
        path.addQuadCurve(to: CGPoint(x: x(tailW), y: bottom - corner),
                          control: CGPoint(x: x(tailW), y: bottom))
        // 左侧上行到顶端圆角
        path.addLine(to: CGPoint(x: x(tailW), y: corner + joinDepth))
        // 尾巴内侧：从侧边长而缓地内凹着收到尖端
        path.addCurve(to: CGPoint(x: x(tailW * 0.06), y: corner + tipDepth + 0.9),
                      control1: CGPoint(x: x(tailW * 0.74), y: corner + joinDepth * 0.62),
                      control2: CGPoint(x: x(tailW * 0.30), y: corner + tipDepth + 2.2))
        // 尖端：留一点小圆角，避免像针尖
        path.addQuadCurve(to: CGPoint(x: x(tailW * 0.06), y: corner + tipDepth - 0.5),
                          control: CGPoint(x: x(0), y: corner + tipDepth))
        // 尾巴外侧：从尖端顺势收进顶端圆角（与圆角相切，不留折角）
        path.addCurve(to: CGPoint(x: x(tailW), y: corner),
                      control1: CGPoint(x: x(tailW * 0.44), y: corner + tipDepth - 0.9),
                      control2: CGPoint(x: x(tailW * 0.86), y: corner + 1.0))
        // 左上角
        path.addQuadCurve(to: CGPoint(x: x(tailW + corner), y: 0),
                          control: CGPoint(x: x(tailW), y: 0))
        path.closeSubpath()
        return path
    }
}

/// 气泡外观：底色 + 尾巴留白内边距 + 对方消息的细描边。
/// 对应 Android `AimMessageBubble` 里 `Surface(shape = LineBubbleShape, border = …)` + 内边距规则。
struct AimBubbleChrome: ViewModifier {
    let isMine: Bool
    var topPadding: CGFloat = 12
    var bottomPadding: CGFloat = 10
    /// 左右基础内边距（Android 13dp），尾巴侧再加 `tailWidth`。
    var horizontalPadding: CGFloat = 13
    var tailWidth: CGFloat = 10

    func body(content: Content) -> some View {
        content
            .padding(.leading, horizontalPadding + (isMine ? 0 : tailWidth))
            .padding(.trailing, horizontalPadding + (isMine ? tailWidth : 0))
            .padding(.top, topPadding)
            .padding(.bottom, bottomPadding)
            .background {
                AimBubbleShape(isMine: isMine, tailWidth: tailWidth)
                    .fill(isMine ? AimTheme.chatMine : AimTheme.chatOther)
                    .overlay {
                        if !isMine {
                            AimBubbleShape(isMine: isMine, tailWidth: tailWidth)
                                .stroke(AimTheme.chatOtherBorder, lineWidth: 1)
                        }
                    }
            }
    }
}

extension View {
    /// 套上聊天气泡外观（自己=品牌蓝白字，对方=白/深灰气泡 + 细描边）。
    func aimBubble(isMine: Bool, topPadding: CGFloat = 12, bottomPadding: CGFloat = 10) -> some View {
        modifier(AimBubbleChrome(isMine: isMine, topPadding: topPadding, bottomPadding: bottomPadding))
    }
}