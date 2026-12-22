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
                    Text(displayName)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 4)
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
        case .location(_, _, let description):
            textBubble(text: "📍 \(description)", secondary: true)
        case .quote(let text, let quotedSender, let quotedText):
            quoteBubble(text: text, sender: quotedSender, quoted: quotedText)
        case .merge(let title, _, let count):
            textBubble(text: "🗂 \(title)（\(count) 条）", secondary: true)
        case .card(_, let nickname, _):
            textBubble(text: "👤 名片：\(nickname)", secondary: true)
        case .sticker(let url):
            stickerBubble(url: url)
        case .callRecord(_, let video, let status, _, let duration, _):
            HStack(spacing: 6) {
                Image(systemName: video ? "video.fill" : "phone.fill")
                Text("\(video ? "视频" : "语音")通话 · \(Self.callStatusText(status)) \(duration > 0 ? Formatters.duration(duration) : "")")
                    .font(.footnote)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        case .text(let text):
            textBubble(text: text)
        case .notice(let label, _):
            textBubble(text: label, secondary: true)
        case .unsupported(_, let text):
            textBubble(text: "暂不支持的消息：\(text)", secondary: true)
        }
    }

    private func textBubble(text: String, secondary: Bool = false) -> some View {
        Text(text)
            .font(.body)
            .foregroundStyle(secondary ? Color.secondary : (isMine ? Color.white : Color.primary))
            .textSelection(.enabled)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// 表情（customElem / sticker）：服务端给的是图片地址，直接渲染；无地址时降级成文字占位。
    @ViewBuilder
    private func stickerBubble(url: String) -> some View {
        if let link = URL(string: url), !url.isEmpty {
            AsyncImage(url: link) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFit()
                case .failure:
                    textBubble(text: "[表情]", secondary: true)
                default:
                    ProgressView().frame(width: 72, height: 72)
                }
            }
            .frame(maxWidth: 132, maxHeight: 132)
        } else {
            textBubble(text: "[表情]", secondary: true)
        }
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
                .foregroundStyle(isMine ? Color.white : Color.primary)
                .textSelection(.enabled)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func imageBubble(url: String, thumb: String, width: Int, height: Int) -> some View {
        let ratio: CGFloat = (width > 0 && height > 0) ? CGFloat(width) / CGFloat(height) : 0.78
        let clamped = min(max(ratio, 0.5), 1.6)
        return Button(action: onTapImage) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.secondary.opacity(0.12))
                if let imageURL = URL(string: thumb.isEmpty ? url : thumb), !(thumb.isEmpty && url.isEmpty) {
                    AsyncImage(url: imageURL) { phase in
                        if case .success(let image) = phase {
                            image.resizable().scaledToFill()
                        } else {
                            ProgressView()
                        }
                    }
                } else {
                    Image(systemName: "photo").font(.title2).foregroundStyle(.secondary)
                }
            }
            .frame(width: 170 * clamped, height: 170)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func videoBubble(thumb: String, duration: Int) -> some View {
        Button(action: onTapVideo) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.65))
                if let url = URL(string: thumb), !thumb.isEmpty {
                    AsyncImage(url: url) { phase in
                        if case .success(let image) = phase {
                            image.resizable().scaledToFill()
                        } else {
                            Color.clear
                        }
                    }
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
            .foregroundStyle(isMine ? Color.white : Color.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(minWidth: 78, alignment: .leading)
            .background(background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
            .foregroundStyle(isMine ? Color.white : Color.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: 220, alignment: .leading)
            .background(background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var background: Color {
        isMine ? Color.accentColor : Color(.secondarySystemGroupedBackground)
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
