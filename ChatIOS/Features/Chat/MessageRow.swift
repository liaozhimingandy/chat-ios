import SwiftUI

struct MessageRow: View {
    let message: ChatMessage
    let me: String
    let isGroup: Bool
    let showsName: Bool
    let isPlayingVoice: Bool
    let onTapImage: () -> Void
    let onTapVideo: () -> Void
    let onTapVoice: () -> Void
    let onTapFile: () -> Void
    /// 点击通话记录重新发起通话，参数为是否视频通话。
    var onTapCallRecord: ((Bool) -> Void)? = nil
    var onMentionClick: ((MentionElem) -> Void)? = nil
    var stickerModel: ChatViewModel? = nil

    /// 位置卡片的地图选择面板开关（每个气泡独立）。
    @State private var showLocationMapChooser = false

    private var isMine: Bool { message.isMine(me) }
    private var body_: MessageBody { message.body }

    var body: some View {
        Group {
            if message.isRevoked {
                revokedRow
            } else if case .notice(let label, let detail) = body_ {
                noticeRow(label: label, detail: detail)
            } else {
                contentRow
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 3)
    }

    // MARK: - 常规消息

    private var contentRow: some View {
        HStack(alignment: .top, spacing: 8) {
            if isMine {
                Spacer(minLength: 40)
                statusIndicator
            } else {
                AvatarView(url: message.senderFaceURL, name: displayName, size: 36)
            }

            VStack(alignment: isMine ? .trailing : .leading, spacing: 3) {
                if showsName && !isMine {
                    // 群聊昵称贴着气泡左上角：与 Android 一致，按「尾巴宽度 + 3」留白，
                    // 让昵称落在气泡内文字的左边缘附近，而不是压在尖角上。
                    Text(displayName)
                        .font(.caption2)
                        .foregroundStyle(AimTheme.textSecondary)
                        .padding(.leading, 14)
                }
                bubble
            }

            if !isMine {
                Spacer(minLength: 40)
            } else {
                AvatarView(url: message.senderFaceURL, name: displayName, size: 36)
            }
        }
    }

    private var displayName: String {
        message.senderNickname.isEmpty ? message.sendID : message.senderNickname
    }

    @ViewBuilder
    private var bubble: some View {
        switch body_ {
        case .image(let url, let thumb, let width, let height, _):
            imageBubble(url: url, thumb: thumb, width: width, height: height)
        case .video(_, let thumb, let duration, _):
            videoBubble(thumb: thumb, duration: duration)
        case .voice(_, let duration):
            voiceBubble(duration: duration)
        case .file(_, let name, let size, _):
            fileBubble(name: name, size: size)
        case .location(let body):
            locationBubble(body)
        case .quote(let text, let quotedSender, let quotedText):
            quoteBubble(text: text, sender: quotedSender, quoted: quotedText)
        case .merge(let title, _, let count):
            textBubble(text: "🗂 \(title)（\(count) 条）", secondary: true)
        case .card(_, let nickname, _):
            textBubble(text: "👤 名片：\(nickname)", secondary: true)
        case .sticker(let body):
            if let stickerModel {
                StickerBubbleView(model: stickerModel, sticker: body)
            } else {
                stickerBubble(url: body.url)
            }
        case .callRecord(_, let video, let status, _, let duration, _):
            callRecordBubble(video: video, status: status, duration: duration)
        case .text(let text):
            textBubble(text: text)
        case .atText(let text, let mentions, let quotedSender, let quotedText):
            atTextBubble(text: text, mentions: mentions, quotedSender: quotedSender, quotedText: quotedText)
        case .notice(let label, _):
            textBubble(text: label, secondary: true)
        case .unsupported(_, let text):
            textBubble(text: "暂不支持的消息：\(text)", secondary: true)
        }
    }


    /// 通话记录气泡：整块可点击，按原通话类型重新发起语音/视频通话（参考微信）。
    private func callRecordBubble(video: Bool, status: String, duration: Int) -> some View {
        let label = HStack(spacing: 6) {
            Image(systemName: video ? "video.fill" : "phone.fill")
            Text("\(video ? "视频" : "语音")通话 · \(Self.callStatusText(status)) \(duration > 0 ? Formatters.duration(duration) : "")")
                .font(.footnote)
        }
        .foregroundStyle(isMine ? Color.white : AimTheme.textPrimary)
        .aimBubble(isMine: isMine, topPadding: 9, bottomPadding: 9)

        return Group {
            if let onTapCallRecord {
                Button { onTapCallRecord(video) } label: { label }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(video ? "视频" : "语音")通话，点击重新发起\(video ? "视频" : "语音")通话")
            } else {
                label
            }
        }
    }

    private func textBubble(text: String, secondary: Bool = false) -> some View {
        Text(text)
            .font(.body)
            .foregroundStyle(secondary ? AimTheme.textSecondary : (isMine ? Color.white : AimTheme.textPrimary))
            .textSelection(.enabled)
            // 与 Android AimMessageBubble 同一套气泡：文字消息走带尾巴的 AimBubbleShape
            .aimBubble(isMine: isMine)
    }

    /// 群聊 @ 消息：引用块（如有）+ 高亮可点击的 mention 文本。
    private func atTextBubble(text: String, mentions: [MentionElem], quotedSender: String, quotedText: String) -> some View {
        let sorted = mentions.sorted { $0.start < $1.start }
        var attributed = AttributedString()
        let ns = text as NSString
        let baseColor: Color = isMine ? .white : .primary
        var cursor = 0
        for (idx, mention) in sorted.enumerated() {
            guard mention.start >= cursor, mention.end <= ns.length, mention.start <= ns.length else { continue }
            if mention.start > cursor {
                var plain = AttributedString(ns.substring(with: NSRange(location: cursor, length: mention.start - cursor)))
                plain.foregroundColor = baseColor
                attributed.append(plain)
            }
            var piece = AttributedString(ns.substring(with: NSRange(location: mention.start, length: mention.length)))
            piece.foregroundColor = isMine ? AimTheme.mentionHighlight : AimTheme.brandPrimary
            piece.font = .body.bold()
            piece.link = URL(string: "aim-mention://\(idx)")
            attributed.append(piece)
            cursor = mention.end
        }
        if cursor < ns.length {
            var tail = AttributedString(ns.substring(with: NSRange(location: cursor, length: ns.length - cursor)))
            tail.foregroundColor = baseColor
            attributed.append(tail)
        }
        return VStack(alignment: .leading, spacing: 6) {
            if !quotedText.isEmpty || !quotedSender.isEmpty {
                HStack(spacing: 6) {
                    Rectangle().fill(Color.secondary.opacity(0.35)).frame(width: 2)
                    Text(quotedText.isEmpty ? "引用消息" : "\(quotedSender.isEmpty ? "" : quotedSender + "：")\(quotedText)")
                        .font(.caption)
                        .foregroundStyle(isMine ? Color.white.opacity(0.8) : Color.secondary)
                        .lineLimit(2)
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 8)
                .background(Color.black.opacity(isMine ? 0.12 : 0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            Text(attributed)
                .font(.body)
                .textSelection(.enabled)
                .aimBubble(isMine: isMine)
                .environment(\.openURL, OpenURLAction { url in
                    if url.scheme == "aim-mention", let host = url.host, let idx = Int(host), idx < sorted.count {
                        onMentionClick?(sorted[idx])
                        return .handled
                    }
                    return .systemAction
                })
        }
    }

    /// 表情（customElem / sticker）：服务端给的是图片地址，直接渲染；无地址时降级成文字占位。
    /// 旧协议贴纸兜底（仅 url）；新协议走 StickerBubbleView 的稳定 assetID 解析链路。
    @ViewBuilder
    private func stickerBubble(url: String) -> some View {
        if let link = AimMediaUrl.url(url), !url.isEmpty {
            stickerRemoteImage(link)
                .frame(maxWidth: 132, maxHeight: 132)
        } else {
            textBubble(text: "[表情]", secondary: true)
        }
    }

    /// 表情图片：用显式 `(Phase) -> AnyView` 闭包，避免大文件里的泛型推断失败。
    private func stickerRemoteImage(_ link: URL) -> some View {
        let render: (AimImagePhase) -> AnyView = { phase in
            switch phase {
            case .success(let image):
                return AnyView(image.resizable().scaledToFit())
            case .failure:
                return AnyView(self.textBubble(text: "[表情]", secondary: true))
            case .empty:
                return AnyView(ProgressView().frame(width: 72, height: 72))
            }
        }
        return AimAsyncImage(url: link, content: render)
    }

    private func quoteBubble(text: String, sender: String, quoted: String) -> some View {        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Rectangle().fill(Color.secondary.opacity(0.35)).frame(width: 2)
                Text(quoted.isEmpty ? "引用消息" : "\(sender.isEmpty ? "" : sender + "：")\(quoted)")
                    .font(.caption)
                    .foregroundStyle(isMine ? Color.white.opacity(0.8) : Color.secondary)
                    .lineLimit(2)
            }
            .padding(.vertical, 6)
            .padding(.horizontal, 8)
            .background(Color.black.opacity(isMine ? 0.12 : 0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            Text(text)
                .font(.body)
                .foregroundStyle(isMine ? Color.white : AimTheme.textPrimary)
                .textSelection(.enabled)
        }
        .aimBubble(isMine: isMine)
    }

    private func imageBubble(url: String, thumb: String, width: Int, height: Int) -> some View {
        let ratio: CGFloat = (width > 0 && height > 0) ? CGFloat(width) / CGFloat(height) : 0.78
        let clamped = min(max(ratio, 0.5), 1.6)
        return Button(action: onTapImage) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.secondary.opacity(0.12))
                if let imageURL = AimMediaUrl.url(thumb.isEmpty ? url : thumb), !(thumb.isEmpty && url.isEmpty) {
                    remoteFillImage(imageURL)
                } else {
                    Image(systemName: "photo").font(.title2).foregroundStyle(.secondary)
                }
            }
            .frame(width: 170 * clamped, height: 170)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    /// 图片消息：等比填充，加载中显示进度。
    private func remoteFillImage(_ link: URL) -> some View {
        let render: (AimImagePhase) -> AnyView = { phase in
            if case .success(let image) = phase { return AnyView(image.resizable().scaledToFill()) }
            return AnyView(ProgressView())
        }
        return AimAsyncImage(url: link, content: render)
    }

    /// 视频封面：等比填充，加载中保持透明（不遮挡播放按钮）。
    private func remoteCoverImage(_ link: URL) -> some View {
        let render: (AimImagePhase) -> AnyView = { phase in
            if case .success(let image) = phase { return AnyView(image.resizable().scaledToFill()) }
            return AnyView(Color.clear)
        }
        return AimAsyncImage(url: link, content: render)
    }

    private func videoBubble(thumb: String, duration: Int) -> some View {
        Button(action: onTapVideo) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.65))
                if let url = AimMediaUrl.url(thumb), !thumb.isEmpty {
                    remoteCoverImage(url)
                }
                Image(systemName: "play.circle.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.white.opacity(0.92))
                if duration > 0 {
                    Text(Formatters.duration(Int64(duration)))
                        .font(.caption2)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.45), in: Capsule())
                        .padding(8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
            }
            .frame(width: 170, height: 170)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func voiceBubble(duration: Int) -> some View {
        Button(action: onTapVoice) {
            HStack(spacing: 6) {
                Image(systemName: isPlayingVoice ? "waveform" : "play.fill")
                    .font(.footnote)
                Text(Formatters.duration(Int64(max(duration, 1))))
                    .font(.footnote)
            }
            .foregroundStyle(isMine ? Color.white : AimTheme.textPrimary)
            .padding(.horizontal, 4)
            .frame(minWidth: 78, alignment: .leading)
            .aimBubble(isMine: isMine, topPadding: 8, bottomPadding: 8)
        }
        .buttonStyle(.plain)
    }

    private func fileBubble(name: String, size: Int64) -> some View {
        Button(action: onTapFile) {
            HStack(spacing: 10) {
                Image(systemName: "doc.fill")
                    .font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.subheadline)
                        .lineLimit(2)
                    Text(Formatters.fileSize(size))
                        .font(.caption2)
                        .opacity(0.7)
                }
            }
            .foregroundStyle(isMine ? Color.white : AimTheme.textPrimary)
            .frame(maxWidth: 220, alignment: .leading)
            .aimBubble(isMine: isMine)
        }
        .buttonStyle(.plain)
    }

    /// 位置卡片：地点名/地址/坐标与精度。没有地图瓦片，也不会因为地址解析失败而不可用。
    @ViewBuilder
    private func locationBubble(_ body: LocationBody) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "mappin.circle.fill")
                    .font(.system(size: 16))
                Text(body.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }

            let address = body.effectiveAddress
            if !address.isEmpty && address != body.title {
                Text(address)
                    .font(.caption)
                    .opacity(0.75)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .padding(.leading, 22)
            }

            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill((isMine ? Color.white : AimTheme.brandPrimary).opacity(0.18))
                        .frame(width: body.coarse ? 30 : 22, height: body.coarse ? 30 : 22)
                    Image(systemName: "location.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(isMine ? Color.white : AimTheme.brandPrimary)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(body.hasValidCoordinate ? body.coordinatesText : "坐标不可用")
                        .font(.caption.weight(.medium))
                    Text("\(body.accuracyText) · \(body.coordinateSystem)")
                        .font(.caption2)
                        .opacity(0.7)
                }
                Spacer(minLength: 4)
                Image(systemName: "map")
                    .font(.system(size: 14))
                    .opacity(0.8)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                (isMine ? Color.white : AimTheme.brandPrimary).opacity(0.12),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )

            if body.coarse {
                Text("该位置为粗略定位，可能不够准确")
                    .font(.caption2)
                    .opacity(0.75)
            }

            Text("点击用地图 App 查看")
                .font(.caption2)
                .opacity(0.6)
        }
        .foregroundStyle(isMine ? Color.white : AimTheme.textPrimary)
        .frame(maxWidth: 240, alignment: .leading)
        .aimBubble(isMine: isMine)
        .contentShape(Rectangle())
        .onTapGesture { showLocationMapChooser = body.hasValidCoordinate }
        .confirmationDialog("选择地图", isPresented: $showLocationMapChooser, titleVisibility: .visible) {
            ForEach(MapLauncher.options(latitude: body.latitude, longitude: body.longitude,
                                        title: body.title, address: body.effectiveAddress)) { option in
                Button("\(option.label)（\(option.subtitle)）") { MapLauncher.open(option) }
            }
            Button("复制坐标") {
                MapLauncher.copyCoordinates(latitude: body.latitude, longitude: body.longitude)
            }
            Button("取消", role: .cancel) {}
        }
    }

    @ViewBuilder
    private var statusIndicator: some View {
        switch message.status {
        case MessageStatus.sending:
            ProgressView().scaleEffect(0.7).frame(width: 18)
        case MessageStatus.failed:
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(.red)
                .font(.footnote)
                .frame(width: 18)
        default:
            EmptyView()
        }
    }

    // MARK: - 特殊行

    private var revokedRow: some View {
        Text(isMine ? "你撤回了一条消息" : "对方撤回了一条消息")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 2)
    }

    private func noticeRow(label: String, detail: String) -> some View {
        VStack(spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            if !detail.isEmpty, !detail.hasPrefix("{") {
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
    }

    static func callStatusText(_ status: String) -> String {
        switch status {
        case "completed", "ended": return "已结束"
        case "rejected": return "已拒绝"
        case "cancelled": return "已取消"
        case "timeout", "no_answer": return "未接听"
        default: return status.isEmpty ? "已结束" : status
        }
    }
}
