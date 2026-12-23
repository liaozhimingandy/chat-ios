import SwiftUI

// MARK: - 账号与安全

struct AccountSecurityView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var auth: AuthRepository

    @State private var devices: [AimDevice] = []
    @State private var loading = false
    @State private var error: String?
    @State private var confirmLogoutAll = false
    @State private var revokedCount: Int?
    @State private var syncing = false

    var body: some View {
        List {
            Section("当前账号") {
                KeyValueRow(label: "userID", value: auth.session?.userID ?? "-")
                KeyValueRow(label: "登录方式", value: auth.session?.fromAccountCenter == true ? "账户中心（Logto）" : "Token")
                KeyValueRow(label: "凭证过期时间",
                            value: auth.session.map { Formatters.chatTimestamp($0.expiresAtMs) } ?? "-")
                KeyValueRow(label: "本机设备 ID", value: auth.deviceIdentity.deviceID)
            }

            Section {
                Button {
                    Task { await syncProfile() }
                } label: {
                    HStack {
                        Label("从账户中心同步资料", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        if syncing { ProgressView() }
                    }
                }
                .disabled(syncing)
            } footer: {
                Text("用账户中心（Logto）的昵称与头像覆盖 AIM 上的资料，适合在账户中心改过名之后同步。")
            }

            Section {
                if loading {
                    HStack { ProgressView(); Text("加载设备…").font(.footnote) }
                }
                ForEach(devices) { device in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(device.deviceName.isEmpty ? device.typeLabel : device.deviceName)
                                .font(.subheadline.weight(.medium))
                            if device.isCurrent {
                                Text("当前设备")
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.green.opacity(0.15), in: Capsule())
                            }
                            Spacer()
                            Text(device.status)
                                .font(.caption2)
                                .foregroundStyle(device.status.lowercased().contains("active") ? .green : .secondary)
                        }
                        Text("\(device.typeLabel) · \(device.osVersion) · v\(device.appVersion)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(Formatters.lastActive(device.lastActiveAt))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 2)
                    .swipeActions {
                        if !device.isCurrent {
                            Button(role: .destructive) {
                                Task { await revoke(device.deviceID) }
                            } label: { Label("下线", systemImage: "xmark.circle") }
                        }
                    }
                }
            } header: {
                Text("登录设备")
            } footer: {
                Text("远端下线会立即吊销该设备的会话，被下线的设备需要重新登录。")
            }

            if let error {
                Section { Text(error).font(.footnote).foregroundStyle(.red) }
            }
            if let revokedCount {
                Section { Text("已退出 \(revokedCount) 个其它设备").font(.footnote).foregroundStyle(.green) }
            }

            Section {
                Button(role: .destructive) {
                    confirmLogoutAll = true
                } label: {
                    Label("退出所有其他设备", systemImage: "rectangle.badge.xmark")
                }
            }
        }
        .navigationTitle("账号与安全")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await loadDevices() }
        .task { await loadDevices() }
        .confirmationDialog("将吊销除当前设备外的所有登录会话。", isPresented: $confirmLogoutAll, titleVisibility: .visible) {
            Button("退出其他设备", role: .destructive) {
                Task { await logoutAll() }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func syncProfile() async {
        syncing = true
        defer { syncing = false }
        do {
            let text = try await auth.syncProfileFromAccountCenter()
            error = nil
            revokedCount = nil
            env.toast = text
        } catch {
            self.error = error.asAimError.displayMessage
        }
    }

    private func loadDevices() async {
        loading = true
        defer { loading = false }
        do {
            devices = try await auth.devices()
            error = nil
        } catch {
            self.error = error.asAimError.displayMessage
        }
    }

    private func revoke(_ deviceID: String) async {
        do {
            try await auth.revokeDevice(deviceID)
            await loadDevices()
        } catch {
            self.error = error.asAimError.displayMessage
        }
    }

    private func logoutAll() async {
        do {
            revokedCount = try await auth.logoutAllDevices()
            await loadDevices()
        } catch {
            self.error = error.asAimError.displayMessage
        }
    }
}

// MARK: - 登录设备

struct DevicesView: View {
    @EnvironmentObject private var auth: AuthRepository

    @State private var devices: [AimDevice] = []
    @State private var loading = false
    @State private var error: String?
    @State private var confirmSelfLogout = false

    var body: some View {
        List {
            if loading && devices.isEmpty {
                HStack { ProgressView(); Text("加载中…").font(.footnote) }
            }
            ForEach(devices) { device in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(device.deviceName.isEmpty ? device.typeLabel : device.deviceName).font(.subheadline.weight(.medium))
                        if device.isCurrent {
                            Text("本机").font(.caption2)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.15), in: Capsule())
                        }
                        Spacer()
                        Button(role: .destructive) {
                            if device.isCurrent {
                                confirmSelfLogout = true
                            } else {
                                Task { await revoke(device.deviceID) }
                            }
                        } label: {
                            Text(device.isCurrent ? "退出登录" : "下线")
                                .font(.footnote)
                        }
                        .buttonStyle(.borderless)
                    }
                    Text("\(device.typeLabel) · \(device.osVersion) · \(device.platform)")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(Formatters.lastActive(device.lastActiveAt))
                        .font(.caption2).foregroundStyle(.tertiary)
                }
                .padding(.vertical, 2)
            }
            if let error {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            if devices.isEmpty && !loading {
                Text("没有设备记录").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("登录设备")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
        .confirmationDialog("退出当前设备后会回到登录页。", isPresented: $confirmSelfLogout, titleVisibility: .visible) {
            Button("退出登录", role: .destructive) {
                Task { await auth.logout() }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            devices = try await auth.devices()
            error = nil
        } catch {
            self.error = error.asAimError.displayMessage
        }
    }

    private func revoke(_ deviceID: String) async {
        do {
            try await auth.revokeDevice(deviceID)
            await load()
        } catch {
            self.error = error.asAimError.displayMessage
        }
    }
}

// MARK: - 隐私

struct PrivacyView: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        List {
            Section {
                NavigationLink {
                    BlacklistView()
                } label: {
                    SettingsRow(title: "黑名单", icon: "hand.raised.fill", iconTint: .red)
                }
                NavigationLink {
                    PermissionSettingsView()
                } label: {
                    SettingsRow(title: "权限管理", icon: "checkmark.shield.fill", iconTint: .teal)
                }
            } footer: {
                Text("加入黑名单后，对方无法给你发送好友申请。")
            }

            Section {
                Toggle("通知显示消息详情", isOn: $settings.notificationPreview)
            } footer: {
                Text("关闭后通知只显示“你收到一条新消息”。")
            }

            Section {
                Label("已读回执", systemImage: "checkmark.message")
                    .foregroundStyle(.secondary)
                Text("当前 AIM Server 未提供已读回执接口，因此不在线路上伪造“已读”状态。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Label("端到端加密", systemImage: "lock.rotation")
                    .foregroundStyle(.secondary)
                Text("当前阶段整链路使用 TLS + 服务端权限控制，端到端加密尚未启用。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("隐私")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct BlacklistView: View {
    @EnvironmentObject private var auth: AuthRepository
    @State private var entries: [Friend] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        List {
            ForEach(entries) { entry in
                HStack(spacing: 12) {
                    AvatarView(url: entry.faceURL, name: entry.displayName, size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.displayName)
                        Text(entry.friendUserID).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("移出") {
                        Task { await remove(entry) }
                    }
                    .font(.footnote)
                    .buttonStyle(.borderless)
                }
            }
            if let error {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            if entries.isEmpty && !loading {
                Text("黑名单为空").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("黑名单")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            entries = try await auth.backend.blacklist()
            error = nil
        } catch {
            self.error = error.asAimError.displayMessage
        }
    }

    private func remove(_ entry: Friend) async {
        do {
            try await auth.backend.removeBlack(userID: entry.friendUserID)
            await load()
        } catch {
            self.error = error.asAimError.displayMessage
        }
    }
}

// MARK: - 通知

struct NotificationSettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @State private var authorized = true

    var body: some View {
        List {
            Section {
                Toggle("接收消息通知", isOn: $settings.notificationsEnabled)
                Toggle("通知声音", isOn: $settings.notificationSound)
                Toggle("显示消息内容", isOn: $settings.notificationPreview)
                Toggle("来电铃声", isOn: $settings.incomingCallRingtone)
            }
            Section {
                HStack {
                    Text("系统通知权限")
                    Spacer()
                    Text(authorized ? "已授权" : "未授权")
                        .foregroundStyle(authorized ? .green : .red)
                }
                if !authorized {
                    Button("前往系统设置") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                }
            } footer: {
                Text("后台离线推送依赖服务端 APNs 通道；当前版本仅支持进程存活时的本地通知。")
            }
        }
        .navigationTitle("通知")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            authorized = settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
        }
    }
}

// MARK: - 通用

struct GeneralSettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var env: AppEnvironment
    @State private var cacheSize: String = "-"
    @State private var cleared = false

    var body: some View {
        List {
            Section {
                Picker("主题", selection: $settings.appearance) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
            }

            Section {
                NavigationLink("字体大小") { FontSizeView() }
                Toggle("关怀模式", isOn: $settings.careMode)
            } header: {
                Text("显示")
            } footer: {
                Text("关怀模式会统一放大字号到 130%，便于长辈阅读；关闭后恢复手动设置的字体大小。")
            }

            Section {
                Toggle("仅在 Wi-Fi 下自动下载媒体", isOn: $settings.autoDownloadWifiOnly)
                Toggle("允许打开明文网页", isOn: $settings.allowCleartextWeb)
            } header: {
                Text("网络与网页")
            } footer: {
                Text("图片、语音、视频与文件默认在打开时下载。明文 HTTP 不加密传输，内容可能被窃听或篡改，默认关闭。")
            }

            Section {
                NavigationLink("发现页管理") { DiscoveryManageView() }
            }

            Section {
                HStack {
                    Text("临时文件占用")
                    Spacer()
                    Text(cacheSize).foregroundStyle(.secondary)
                }
                NavigationLink("存储空间") { StorageSettingsView() }
                Button(role: .destructive) {
                    clearCache()
                } label: {
                    Label(cleared ? "已清理" : "清理临时文件", systemImage: "trash")
                }
                .disabled(cleared)
            } header: {
                Text("存储")
            }

            Section {
                NavigationLink("服务器设置") { ServerSettingsView() }
            }
        }
        .navigationTitle("通用")
        .navigationBarTitleDisplayMode(.inline)
        .task { await measureCache() }
    }

    private func measureCache() async {
        let dir = AppPaths.tempMediaDir
        let size = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]))
            .map { urls in urls.reduce(Int64(0)) { $0 + MediaStore.fileSize($1) } } ?? 0
        cacheSize = Formatters.fileSize(size)
    }

    private func clearCache() {
        let dir = AppPaths.tempMediaDir
        if let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for item in items { try? FileManager.default.removeItem(at: item) }
        }
        cleared = true
        cacheSize = "0 B"
        env.toast = "临时文件已清理"
    }
}

// MARK: - 服务器设置

struct ServerSettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var auth: AuthRepository
    @State private var api = ""
    @State private var ws = ""
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                TextField("API 地址", text: $api)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                TextField("WebSocket 地址", text: $ws)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
            } header: {
                Text("当前环境")
            } footer: {
                Text("Debug 包可修改并持久保存；Release 包固定使用 Info.plist 中的生产地址，不允许在客户端切换到 http。")
            }

            Section {
                Button("保存并重新连接") {
                    save()
                }
                Button("恢复默认地址", role: .destructive) {
                    settings.resetServerToDefault()
                    api = settings.server.apiBaseURL
                    ws = settings.server.webSocketURL
                }
            }

            if let error {
                Section { Text(error).font(.footnote).foregroundStyle(.red) }
            }

            Section {
                KeyValueRow(label: "SDK 状态", value: auth.backend.isLinked ? "已链接" : "未链接")
                KeyValueRow(label: "平台标识", value: "\(AppConfig.defaultIOSPlatformID) (iOS)")
            }

            Section {
                KeyValueRow(label: "文件域名", value: settings.server.fileBaseURL ?? "-")
                KeyValueRow(label: "RTC 域名", value: settings.server.rtcBaseURL ?? "-")
            } header: {
                Text("由服务端下发")
            } footer: {
                Text("文件与 RTC 域名不在客户端拼接：上传地址由上传接口返回，RTC 房间与 Token 由信令返回。这里仅展示当前环境的标识，便于排障对照。")
            }
        }
        .navigationTitle("服务器")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            api = settings.server.apiBaseURL
            ws = settings.server.webSocketURL
        }
    }

    private func save() {
        #if DEBUG
        let apiTrimmed = api.trimmingCharacters(in: .whitespacesAndNewlines)
        let wsTrimmed = ws.trimmingCharacters(in: .whitespacesAndNewlines)
        guard URL(string: apiTrimmed) != nil, URL(string: wsTrimmed) != nil else {
            error = "地址格式不正确"
            return
        }
        settings.server = ServerConfig(apiBaseURL: apiTrimmed,
                                       webSocketURL: wsTrimmed,
                                       fileBaseURL: settings.server.fileBaseURL,
                                       rtcBaseURL: settings.server.rtcBaseURL)

        Task { await auth.bootstrap() }
        #else
        error = "Release 构建不允许切换服务器"
        #endif
    }
}

// MARK: - 通话记录

struct CallHistoryView: View {
    @EnvironmentObject private var callHistory: CallHistoryStore
    @EnvironmentObject private var auth: AuthRepository
    @EnvironmentObject private var env: AppEnvironment
    @State private var confirmClear = false

    var body: some View {
        List {
            if callHistory.entries.isEmpty {
                Text("暂无通话记录").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(callHistory.entries) { entry in
                HStack(spacing: 12) {
                    AvatarView(url: "", name: entry.peerName.isEmpty ? entry.groupName : entry.peerName, size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.peerName.isEmpty ? entry.groupName : entry.peerName)
                        HStack(spacing: 6) {
                            Image(systemName: entry.video ? "video" : "phone")
                                .font(.caption2)
                            Text(entry.outgoing ? "呼出" : "呼入")
                                .font(.caption2)
                            Text(Self.statusText(entry))
                                .font(.caption2)
                            if entry.durationSeconds > 0 {
                                Text(Formatters.duration(entry.durationSeconds))
                                    .font(.caption2)
                            }
                        }
                        .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(Formatters.conversationTime(entry.startedAt))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    if !entry.groupCall {
                        Button {
                            Task {
                                await env.callManager.start(peerID: entry.peerID,
                                                            peerName: entry.peerName,
                                                            video: entry.video)
                            }
                        } label: {
                            Image(systemName: "phone.arrow.up.right").font(.footnote)
                        }
                        .buttonStyle(.borderless)
                    }
                }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        callHistory.remove(callID: entry.callID)
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
            }
        }
        .navigationTitle("通话记录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) {
                    confirmClear = true
                } label: {
                    Image(systemName: "trash")
                }
                .disabled(callHistory.entries.isEmpty)
            }
        }
        .confirmationDialog("清空本机通话记录？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空", role: .destructive) { callHistory.removeAll() }
            Button("取消", role: .cancel) {}
        }
    }

    private static func statusText(_ entry: CallHistoryEntry) -> String {
        switch entry.status {
        case "rejected": return "已拒绝"
        case "cancelled": return "已取消"
        case "completed": return "已接通"
        default: return entry.status
        }
    }
}

// MARK: - 关于

struct AboutView: View {
    @EnvironmentObject private var auth: AuthRepository
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        List {
            Section {
                HStack {
                    Spacer()
                    VStack(spacing: 8) {
                        Image(systemName: "bubble.left.and.bubble.right.fill")
                            .font(.system(size: 46))
                            .foregroundStyle(.tint)
                        Text("AIM").font(.title2.bold())
                        Text("版本 \(AppConfig.versionDisplay)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.vertical, 12)
                .listRowBackground(Color.clear)
            }

            Section("运行环境") {
                KeyValueRow(label: "API", value: settings.server.apiBaseURL)
                KeyValueRow(label: "WebSocket", value: settings.server.webSocketURL)
                KeyValueRow(label: "文件", value: settings.server.fileBaseURL ?? "-")
                KeyValueRow(label: "RTC", value: settings.server.rtcBaseURL ?? "-")
                KeyValueRow(label: "IM Core", value: auth.backend.isLinked ? "AIM SDK（Go Core）" : "未链接")
                KeyValueRow(label: "Bundle ID", value: AppConfig.bundleIdentifier)
            }

            Section {
                NavigationLink("用户协议") { TermsView() }
                NavigationLink("隐私政策") { PrivacyPolicyView() }
                NavigationLink("权限管理") { PermissionSettingsView() }
            }

            Section {
                Text("AIM 客户端使用 SwiftUI 构建，IM 能力由 Go 编写的 AIM SDK Core 提供，音视频通过 LiveKit 传输。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if let note = auth.backend.availabilityNote {
                Section {
                    Text(note).font(.footnote).foregroundStyle(.orange)
                }
            }
        }
        .navigationTitle("关于")
        .navigationBarTitleDisplayMode(.inline)
    }
}
