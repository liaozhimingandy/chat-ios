import AVKit
import PhotosUI
import SwiftUI

struct ChatView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var events: IMEventHub
    @EnvironmentObject private var calls: CallManager
    @EnvironmentObject private var auth: AuthRepository
    @EnvironmentObject private var settings: AppSettings

    @StateObject private var model: ChatViewModel
    @StateObject private var audio = VoicePlayer()
    @StateObject private var recorder = VoiceRecorder()

    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false
    @State private var showCamera = false
    @State private var showDocumentPicker = false
    @State private var videoURL: URL?
    @State private var previewImage: String?
    @State private var showForward = false
    @State private var forwardMessage: ChatMessage?
    @State private var showForwardForSelection = false
    @State private var confirmDeleteSelection = false
    @State private var showSearch = false
    @State private var showGroupInfo = false
    @State private var confirmClear = false
    @FocusState private var inputFocused: Bool

    init(target: ChatTarget) {
        _model = StateObject(wrappedValue: ChatViewModel(target: target))
    }

    var body: some View {
        VStack(spacing: 0) {
            messageList
            if let error = model.errorMessage {
                ErrorBanner(message: error, onRetry: { Task { await model.reload() } },
                            onDismiss: { model.errorMessage = nil })
            }
            if model.isSelecting {
                selectionBar
            } else {
                inputBar
            }
        }
        .background(settings.chatBackground.color ?? Color(.systemBackground))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 1) {
                    Text(model.target.isGroup ? model.title : model.peerDisplayName())
                        .font(.headline)
                        .lineLimit(1)
                    if !model.subtitle.isEmpty {
                        Text(model.subtitle).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 14) {
                    if !model.isSelecting {
                        Button {
                            showSearch = true
                        } label: {
                            Image(systemName: "magnifyingglass")
                        }
                        .accessibilityLabel("查找聊天记录")
                    }
                    moreMenu
                }
            }
        }
        .task {
            model.bind(env)
            await model.loadIfNeeded()
            await model.markRead()
        }
        .onChange(of: events.incomingMessages) { messages in
            for message in messages { model.applyIncoming(message) }
        }
        .onChange(of: events.sendUpdates) { updates in
            for (_, message) in updates { model.applySendUpdate(message) }
        }
        .onDisappear {
            Task { await model.saveDraft() }
            audio.stop()
            recorder.cancel()
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItems, maxSelectionCount: 9, matching: .any(of: [.images, .videos]))
        .onChange(of: photoItems) { items in
            guard !items.isEmpty else { return }
            Task {
                for item in items { await send(pickerItem: item) }
                photoItems = []
            }
        }
        .sheet(isPresented: $showCamera) {
            CameraPicker { image in
                showCamera = false
                Task { await send(image: image) }
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showDocumentPicker) {
            DocumentPicker { url in
                showDocumentPicker = false
                Task { await send(file: url) }
            }
        }
        .sheet(item: Binding(
            get: { videoURL.map(MediaPreview.init) },
            set: { if $0 == nil { videoURL = nil } }
        )) { preview in
            VideoPlayerSheet(url: preview.url)
        }
        .sheet(item: Binding(
            get: { previewImage.map(MediaPreview.init(urlString:)) },
            set: { if $0 == nil { previewImage = nil } }
        )) { preview in
            ImagePreviewSheet(urlString: preview.url.absoluteString)
        }
        .sheet(isPresented: $showForward) {
            ForwardPickerView { destination in
                showForward = false
                if let message = forwardMessage {
                    Task { await model.forward(message, to: destination) }
                }
            }
        }
        .sheet(isPresented: $showForwardForSelection) {
            ForwardPickerView { destination in
                showForwardForSelection = false
                Task { await model.forwardSelected(to: destination) }
            }
        }
        .sheet(isPresented: $showSearch) {
            ChatSearchView(target: model.target) { message in
                Task { await model.focusOn(message) }
            }
        }
        .confirmationDialog("删除选中的 \(model.selectedIDs.count) 条消息？", isPresented: $confirmDeleteSelection, titleVisibility: .visible) {
            Button("删除", role: .destructive) { model.deleteSelected() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只从本机列表移除，不会删除对方的消息。")
        }
        .sheet(isPresented: $showGroupInfo) {
            if model.target.isGroup {
                GroupDetailView(groupID: model.target.groupID, groupName: model.title)
            }
        }
        .confirmationDialog("清空聊天记录？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空并删除会话", role: .destructive) {
                Task {
                    try? await auth.backend.clearConversation(conversationID: model.target.conversationID)
                    await model.reload()
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("仅清空本机会话记录，对方的消息不会被删除。")
        }
    }

    // MARK: - 列表

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 2) {
                    if model.isLoadingOlder {
                        ProgressView().padding(.vertical, 8)
                    } else if !model.isAtEnd {
                        Button("加载更早的消息") {
                            Task { await model.loadOlder() }
                        }
                        .font(.caption)
                        .padding(.vertical, 8)
                    }

                    if model.isLoadingInitial && model.messages.isEmpty {
                        ProgressView("加载消息…").padding(.top, 40)
                    }

                    ForEach(Array(model.messages.enumerated()), id: \.element.id) { index, message in
                        VStack(spacing: 2) {
                            if shouldShowTime(index: index) {
                                Text(Formatters.chatTimestamp(message.sendTime))
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .padding(.vertical, 6)
                            }
                            HStack(spacing: 6) {
                                if model.isSelecting {
                                    Image(systemName: model.selectedIDs.contains(message.id)
                                          ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 20))
                                        .foregroundStyle(model.selectedIDs.contains(message.id)
                                                         ? Color.accentColor : Color.secondary)
                                        .padding(.leading, 8)
                                }
                                MessageRow(
                                    message: message,
                                    me: model.me,
                                    isGroup: model.target.isGroup,
                                    showsName: model.target.isGroup,
                                    isPlayingVoice: audio.playingID == message.id,
                                    onTapImage: { if model.isSelecting { model.toggleSelection(message) } else { previewImage = imageURL(of: message) } },
                                    onTapVideo: { if model.isSelecting { model.toggleSelection(message) } else { videoURL = URL(string: videoURLString(of: message)) } },
                                    onTapVoice: { if model.isSelecting { model.toggleSelection(message) } else { playVoice(message) } },
                                    onTapFile: { if model.isSelecting { model.toggleSelection(message) } else { openFile(message) } }
                                )
                                .allowsHitTesting(!model.isSelecting)
                            }
                            .background(model.highlightID == message.id
                                        ? Color.accentColor.opacity(0.16) : Color.clear)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                guard model.isSelecting else { return }
                                model.toggleSelection(message)
                            }
                            .id(message.id)
                            .contextMenu { contextMenu(for: message) }
                        }
                    }
                }
                .padding(.vertical, 6)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: model.messages.count) { _ in
                // 从搜索结果跳转时不要被“滚到底部”抢走位置。
                guard model.highlightID == nil else { return }
                scrollToBottom(proxy)
            }
            .onChange(of: model.highlightID) { target in
                guard let target, model.messages.contains(where: { $0.id == target }) else { return }
                withAnimation(.easeInOut(duration: 0.25)) {
                    proxy.scrollTo(target, anchor: .center)
                }
            }
            .onChange(of: inputFocused) { focused in
                if focused { scrollToBottom(proxy) }
            }
            .onAppear { scrollToBottom(proxy, animated: false) }
        }
        .background(Color(.systemGroupedBackground))
    }

    private func shouldShowTime(index: Int) -> Bool {
        guard index > 0 else { return true }
        let current = model.messages[index].sendTime
        let previous = model.messages[index - 1].sendTime
        return current - previous > 5 * 60 * 1000
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool = true) {
        guard let last = model.messages.last else { return }
        if animated {
            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(last.id, anchor: .bottom) }
        } else {
            proxy.scrollTo(last.id, anchor: .bottom)
        }
    }

    // MARK: - 输入栏

    private var inputBar: some View {
        VStack(spacing: 6) {
            if let quoted = model.quoted {
                HStack(spacing: 8) {
                    Rectangle().fill(Color.accentColor).frame(width: 3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(quoted.senderNickname.isEmpty ? "引用" : quoted.senderNickname)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(quoted.preview)
                            .font(.caption)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        model.quoted = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 6)
            }

            if recorder.isRecording {
                recordingBar
            } else {
                HStack(alignment: .bottom, spacing: 8) {
                    Menu {
                        Button { showPhotoPicker = true } label: { Label("相册", systemImage: "photo.on.rectangle") }
                        Button { showCamera = true } label: { Label("拍照", systemImage: "camera") }
                        Button { showDocumentPicker = true } label: { Label("文件", systemImage: "folder") }
                    } label: {
                        Image(systemName: "plus.circle.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 6) {
                        TextField("发送消息…", text: $model.draftText, axis: .vertical)
                            .lineLimit(1...5)
                            .focused($inputFocused)
                            .textFieldStyle(.plain)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        Button {
                            Task { await startRecording() }
                        } label: {
                            Image(systemName: "mic.fill").font(.system(size: 18)).foregroundStyle(.secondary)
                        }
                    }

                    Button {
                        Task { await model.sendText() }
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(canSend ? Color.accentColor : Color.secondary.opacity(0.4))
                    }
                    .disabled(!canSend)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
        }
        .background(.bar)
    }

    private var canSend: Bool {
        !model.draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 多选态底部操作条：转发 / 删除 / 取消。
    private var selectionBar: some View {
        HStack(spacing: 20) {
            Button {
                model.endSelection()
            } label: {
                Label("取消", systemImage: "xmark")
            }
            .foregroundStyle(.secondary)

            Spacer()

            Text("已选 \(model.selectedIDs.count) 条")
                .font(.caption)
                .foregroundStyle(.secondary)

            Spacer()

            Button {
                showForwardForSelection = true
            } label: {
                Label("转发", systemImage: "arrowshape.turn.up.right")
            }
            .disabled(model.selectedIDs.isEmpty)

            Button(role: .destructive) {
                confirmDeleteSelection = true
            } label: {
                Label("删除", systemImage: "trash")
            }
            .disabled(model.selectedIDs.isEmpty)
        }
        .font(.subheadline)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private var recordingBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform.circle.fill")
                .font(.title2)
                .foregroundStyle(.red)
            Text("正在录音 \(Formatters.duration(recorder.seconds))")
                .font(.subheadline)
            Spacer()
            Button("取消") { recorder.cancel() }
                .foregroundStyle(.secondary)
            Button {
                Task { await finishRecording(send: true) }
            } label: {
                Label("发送", systemImage: "paperplane.fill")
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var moreMenu: some View {
        Menu {
            if model.target.isGroup {
                Button { showGroupInfo = true } label: { Label("群聊信息", systemImage: "person.3") }
                Button {
                    Task {
                        await calls.startGroup(groupID: model.target.groupID,
                                               groupName: model.title,
                                               video: false)
                    }
                } label: { Label("发起群语音通话", systemImage: "phone.badge.waveform") }
                Button {
                    Task {
                        await calls.startGroup(groupID: model.target.groupID,
                                               groupName: model.title,
                                               video: true)
                    }
                } label: { Label("发起群视频通话", systemImage: "video.badge.waveform") }
            } else {
                Button {
                    Task { await calls.start(peerID: model.target.peerID, peerName: model.title, video: false) }
                } label: { Label("语音通话", systemImage: "phone") }
                Button {
                    Task { await calls.start(peerID: model.target.peerID, peerName: model.title, video: true) }
                } label: { Label("视频通话", systemImage: "video") }
            }
            Divider()
            Button(role: .destructive) { confirmClear = true } label: {
                Label("清空聊天记录", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
    }

    @ViewBuilder
    private func contextMenu(for message: ChatMessage) -> some View {
        if !model.isSelecting && !message.isRevoked && !message.isNotice {
            Button {
                model.beginSelection(with: message)
            } label: { Label("多选", systemImage: "checkmark.circle") }

            Button {
                UIPasteboard.general.string = message.preview
            } label: { Label("复制", systemImage: "doc.on.doc") }

            Button {
                model.quoted = message
                inputFocused = true
            } label: { Label("引用", systemImage: "quote.bubble") }

            Button {
                forwardMessage = message
                showForward = true
            } label: { Label("转发", systemImage: "arrowshape.turn.up.right") }

            if message.status == MessageStatus.failed {
                Button {
                    Task { await model.retry(message) }
                } label: { Label("重新发送", systemImage: "arrow.clockwise") }
            }

            if message.isMine(model.me), !message.clientMsgID.isEmpty {
                Button(role: .destructive) {
                    Task { await model.revoke(message) }
                } label: { Label("撤回", systemImage: "arrow.uturn.backward") }
            }

            Button(role: .destructive) {
                model.deleteLocally(message)
            } label: { Label("删除", systemImage: "trash") }
        }
    }

    // MARK: - 发送媒体

    private func send(pickerItem: PhotosPickerItem) async {
        do {
            guard let data = try await pickerItem.loadTransferable(type: Data.self) else { return }
            let type = pickerItem.supportedContentTypes.first
            if type?.conforms(to: .movie) == true {
                let url = try MediaStore.writeData(data, ext: "mp4")
                let preview = ChatMessage(clientMsgID: "", contentType: ContentTypes.video, content: url.path)
                await model.sendMedia(.video(path: url.path, duration: 0, fileName: url.lastPathComponent), localPreview: preview)
            } else if let image = UIImage(data: data) {
                let url = try MediaStore.writeImage(image)
                let preview = ChatMessage(clientMsgID: "", contentType: ContentTypes.picture, content: url.path)
                await model.sendMedia(.image(path: url.path), localPreview: preview)
            }
        } catch {
            model.errorMessage = error.asAimError.displayMessage
        }
    }

    private func send(image: UIImage) async {
        do {
            let url = try MediaStore.writeImage(image)
            let preview = ChatMessage(clientMsgID: "", contentType: ContentTypes.picture, content: url.path)
            await model.sendMedia(.image(path: url.path), localPreview: preview)
        } catch {
            model.errorMessage = error.asAimError.displayMessage
        }
    }

    private func send(file: URL) async {
        do {
            let local = try MediaStore.copyIncoming(file)
            let size = MediaStore.fileSize(local)
            let content = "{\"fileName\":\"\(file.lastPathComponent)\",\"fileSize\":\(size),\"fileUrl\":\"\(local.absoluteString)\",\"fileType\":\"\(MediaStore.mimeType(for: local))\"}"
            let preview = ChatMessage(clientMsgID: "", contentType: ContentTypes.file, content: content)
            await model.sendMedia(.file(path: local.path, name: file.lastPathComponent), localPreview: preview)
        } catch {
            model.errorMessage = error.asAimError.displayMessage
        }
    }

    // MARK: - 语音

    private func startRecording() async {
        let ok = await recorder.start()
        if !ok {
            model.errorMessage = recorder.permissionDenied ? "没有麦克风权限，请到系统设置里开启" : "无法开始录音"
        }
    }

    private func finishRecording(send: Bool) async {
        guard let result = recorder.stop() else { return }
        guard send else { return }
        let duration = result.seconds
        let content = "{\"duration\":\(duration),\"sourceUrl\":\"\(result.url.absoluteString)\"}"
        let preview = ChatMessage(clientMsgID: "", contentType: ContentTypes.voice, content: content)
        await model.sendMedia(.sound(path: result.url.path, duration: duration), localPreview: preview)
    }

    private func playVoice(_ message: ChatMessage) {
        guard case .voice(let url, _) = message.body, let link = URL(string: url) else { return }
        audio.toggle(messageID: message.id, url: link, earpiece: settings.earpieceMode)
    }

    private func imageURL(of message: ChatMessage) -> String {
        if case .image(let url, _, _, _, _) = message.body { return url }
        return ""
    }

    private func videoURLString(of message: ChatMessage) -> String {
        if case .video(let url, _, _, _) = message.body { return url }
        return ""
    }

    private func openFile(_ message: ChatMessage) {
        guard case .file(let url, _, _, _) = message.body, !url.isEmpty else { return }
        if url.hasPrefix("http") {
            LinkRouter.open(url)
        } else if let local = URL(string: url), FileManager.default.fileExists(atPath: local.path) {
            videoURL = nil
            previewImage = nil
            NotificationCenter.default.post(name: .aimOpenBrowser, object: local)
        }
    }
}

// MARK: - 辅助 Sheet

struct MediaPreview: Identifiable {
    let url: URL
    var id: String { url.absoluteString }

    init(_ url: URL) { self.url = url }
    init(urlString: String) {
        self.url = URL(string: urlString) ?? URL(fileURLWithPath: urlString)
    }
}

struct VideoPlayerSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VideoPlayer(player: AVPlayer(url: url))
                .ignoresSafeArea()
                .navigationTitle("视频")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("完成") { dismiss() }
                    }
                }
        }
    }
}

struct ImagePreviewSheet: View {
    let urlString: String
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let url = URL(string: urlString) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFit().scaleEffect(scale)
                            .gesture(MagnificationGesture().onChanged { scale = max(1, $0) })
                    case .failure:
                        VStack(spacing: 8) {
                            Image(systemName: "photo").font(.largeTitle)
                            Text("图片加载失败").font(.footnote)
                        }
                        .foregroundStyle(.white.opacity(0.8))
                    default:
                        ProgressView().tint(.white)
                    }
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(16)
            }
        }
    }
}

/// 转发目标选择（会话列表）。
struct ForwardPickerView: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.dismiss) private var dismiss

    @State private var items: [ConversationItem] = []
    @State private var loading = true
    @State private var error: String?

    let onPick: (ChatTarget) -> Void

    var body: some View {
        NavigationStack {
            List(items) { item in
                Button {
                    onPick(ChatTarget(conversationID: item.conversationID, title: item.title,
                                      isGroup: item.isGroup, peerID: item.peerID, groupID: ""))
                } label: {
                    HStack(spacing: 10) {
                        AvatarView(url: item.faceURL, name: item.title, size: 36, square: item.isGroup)
                        Text(item.title).foregroundStyle(.primary)
                        Spacer()
                    }
                }
            }
            .overlay {
                if loading { ProgressView() }
                if let error {
                    ErrorBanner(message: error)
                }
            }
            .navigationTitle("转发给")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .task { await load() }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let raw = try await env.auth.backend.conversations()
            let friends = (try? await env.auth.backend.friends()) ?? []
            let me = env.auth.session?.userID ?? ""
            let nameMap = Dictionary(uniqueKeysWithValues: friends.map { ($0.friendUserID, $0.displayName) })
            items = raw.compactMap { conversation in
                guard !conversation.conversationID.isEmpty else { return nil }
                let isGroup = ConversationIDs.isGroup(conversation.conversationID)
                let peer = isGroup ? "" : ConversationIDs.peer(of: conversation.conversationID, me: me)
                let title = isGroup
                    ? (conversation.showName.isEmpty ? "群聊" : conversation.showName)
                    : (nameMap[peer] ?? (conversation.showName.isEmpty ? peer : conversation.showName))
                return ConversationItem(conversationID: conversation.conversationID, isGroup: isGroup,
                                        peerID: peer, title: title, faceURL: conversation.faceURL)
            }
        } catch {
            self.error = error.asAimError.displayMessage
        }
    }
}
