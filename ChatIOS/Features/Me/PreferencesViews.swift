import SwiftUI

// MARK: - 聊天设置

/// 对应 Android「设置 → 消息与隐私 → 聊天」：聊天背景、听筒模式、清空本机聊天记录。
struct ChatSettingsView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var auth: AuthRepository
    @EnvironmentObject private var settings: AppSettings

    @State private var busy = false
    @State private var result: String?
    @State private var error: String?
    @State private var confirmClear = false

    var body: some View {
        List {
            Section {
                Picker("聊天背景", selection: $settings.chatBackground) {
                    ForEach(ChatBackground.allCases) { item in
                        Text(item.label).tag(item)
                    }
                }
                Toggle("听筒模式", isOn: $settings.earpieceMode)
            } header: {
                Text("外观")
            } footer: {
                Text("听筒模式下语音消息默认从听筒播放，贴近耳朵即可，不会外放。")
            }

            Section {
                Button(role: .destructive) {
                    confirmClear = true
                } label: {
                    HStack {
                        Text("清空本机聊天记录")
                        Spacer()
                        if busy { ProgressView() }
                    }
                }
                .disabled(busy)
            } footer: {
                Text("只清除这台设备上的本地消息，不影响服务器与其它设备。")
            }

            if let result {
                Section { Text(result).font(.footnote).foregroundStyle(.green) }
            }
            if let error {
                Section { Text(error).font(.footnote).foregroundStyle(.red) }
            }
        }
        .navigationTitle("聊天")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("清空本机所有会话的聊天记录？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空", role: .destructive) { Task { await clearAll() } }
            Button("取消", role: .cancel) {}
        }
    }

    private func clearAll() async {
        busy = true
        defer { busy = false }
        result = nil
        error = nil
        do {
            let conversations = try await auth.backend.conversations()
            var cleared = 0
            for conversation in conversations where !conversation.conversationID.isEmpty {
                do {
                    try await auth.backend.clearConversation(conversationID: conversation.conversationID)
                    cleared += 1
                } catch {
                    // 单个会话失败不阻断其它会话，最后统一提示
                }
            }
            result = "已清空 \(cleared) 个会话的本机记录"
            env.toast = result
        } catch {
            self.error = error.asAimError.displayMessage
        }
    }
}

// MARK: - 字体大小

struct FontSizeView: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        List {
            Section("预览") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(.secondary)
                        Text("你好，这是一条示例消息，用来看清当前字号大小。")
                            .font(.system(size: 16 * settings.effectiveFontScale))
                            .padding(10)
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    Text("当前 \(Int(settings.effectiveFontScale * 100))%\(settings.careMode ? "（关怀模式）" : "")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }

            Section {
                HStack(spacing: 10) {
                    Text("小").font(.caption2).foregroundStyle(.secondary)
                    Slider(value: $settings.fontScale, in: 0.85...1.30, step: 0.05)
                    Text("大").font(.title3).foregroundStyle(.secondary)
                }
                Toggle("关怀模式", isOn: $settings.careMode)
            } footer: {
                Text("关怀模式会统一放大字号到 130%，便于长辈阅读；关闭后恢复这里手动设置的倍率。")
            }

            Section {
                Button("恢复默认（100%）") {
                    settings.fontScale = 1.0
                    settings.careMode = false
                }
            }
        }
        .navigationTitle("字体大小")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 发现页管理

struct DiscoveryManageView: View {
    @EnvironmentObject private var settings: AppSettings

    /// 与 DiscoveryView 中的入口 key 一一对应。
    static let scanKey = "scan"

    var body: some View {
        List {
            Section {
                Toggle("扫一扫", isOn: Binding(
                    get: { !settings.isDiscoveryHidden(Self.scanKey) },
                    set: { settings.setDiscovery(Self.scanKey, hidden: !$0) }
                ))
            } footer: {
                Text("关闭后「发现」页不再显示该入口，不影响消息页与通讯录里的扫码添加。")
            }
        }
        .navigationTitle("发现页管理")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - 存储空间

struct StorageSettingsView: View {
    @EnvironmentObject private var env: AppEnvironment

    @State private var voiceBytes: Int64 = 0
    @State private var mediaBytes: Int64 = 0
    @State private var otherBytes: Int64 = 0
    @State private var measuring = false
    @State private var cleared = false

    private var total: Int64 { voiceBytes + mediaBytes + otherBytes }

    var body: some View {
        List {
            Section {
                HStack {
                    Text("已用空间")
                    Spacer()
                    Text(measuring ? "统计中…" : Formatters.fileSize(total))
                        .foregroundStyle(.secondary)
                }
                KeyValueRow(label: "语音", value: Formatters.fileSize(voiceBytes))
                KeyValueRow(label: "图片与视频", value: Formatters.fileSize(mediaBytes))
                KeyValueRow(label: "其它临时文件", value: Formatters.fileSize(otherBytes))
            } header: {
                Text("本机缓存")
            } footer: {
                Text("这里统计的是媒体临时目录；聊天记录本体由 AIM SDK 管理，不在此处清理。")
            }

            Section {
                Button(role: .destructive) {
                    clear()
                } label: {
                    Label(cleared ? "已清理" : "清理缓存", systemImage: "trash")
                }
                .disabled(cleared || measuring)
            }
        }
        .navigationTitle("存储空间")
        .navigationBarTitleDisplayMode(.inline)
        .task { await measure() }
        .refreshable { await measure() }
    }

    private func measure() async {
        measuring = true
        defer { measuring = false }
        let dir = AppPaths.tempMediaDir
        let files = (try? FileManager.default.contentsOfDirectory(at: dir,
                                                                 includingPropertiesForKeys: [.fileSizeKey])) ?? []
        var voice: Int64 = 0
        var media: Int64 = 0
        var other: Int64 = 0
        for file in files {
            let size = MediaStore.fileSize(file)
            switch file.pathExtension.lowercased() {
            case "m4a", "caf", "aac", "mp3", "wav":
                voice += size
            case "jpg", "jpeg", "png", "heic", "mp4", "mov":
                media += size
            default:
                other += size
            }
        }
        voiceBytes = voice
        mediaBytes = media
        otherBytes = other
        cleared = false
    }

    private func clear() {
        let dir = AppPaths.tempMediaDir
        if let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for item in items { try? FileManager.default.removeItem(at: item) }
        }
        voiceBytes = 0
        mediaBytes = 0
        otherBytes = 0
        cleared = true
        env.toast = "缓存已清理"
    }
}
