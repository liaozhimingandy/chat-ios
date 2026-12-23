import SwiftUI

/// 「+」→「位置」的位置确认面板。
///
/// 交互对齐微信/WhatsApp：进入即取当前定位，用户只需确认（或重新定位）后发送，
/// 全程不要求填写地址或经纬度；失败时给出明确原因与可点击的下一步。
struct LocationPickerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @StateObject private var service = LocationService()
    @State private var showMapChooser = false

    /// 确认发送回调，参数为真实定位结果（坐标为 WGS84 原始值）。
    let onSend: (LocationFix) -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch service.state {
                    case .idle, .locating:
                        locatingBlock
                    case .ready(let fix):
                        readyBlock(fix)
                    case .permissionDenied:
                        hintBlock(
                            icon: "hand.raised.fill",
                            title: "定位权限不可用",
                            message: "当前设备限制了定位权限（例如家长控制）。请在系统设置中允许 AIM 使用定位后重试。",
                            actions: AnyView(
                                HStack(spacing: 10) {
                                    primaryButton("打开系统设置") { openAppSettings() }
                                    secondaryButton("重试") { service.locate() }
                                }
                            )
                        )
                    case .permissionDeniedForever:
                        hintBlock(
                            icon: "hand.raised.fill",
                            title: "定位权限已被拒绝",
                            message: "请在系统设置中打开「位置」权限（设置 → AIM → 位置 → 使用 App 期间），然后返回重试。",
                            actions: AnyView(
                                HStack(spacing: 10) {
                                    primaryButton("打开系统设置") { openAppSettings() }
                                    secondaryButton("已开启，重试") { service.locate() }
                                }
                            )
                        )
                    case .serviceDisabled:
                        hintBlock(
                            icon: "location.slash.fill",
                            title: "系统定位服务已关闭",
                            message: "请在「设置 → 隐私与安全性 → 定位服务」中打开定位服务后重试。",
                            actions: AnyView(
                                HStack(spacing: 10) {
                                    primaryButton("打开系统设置") { openAppSettings() }
                                    secondaryButton("重试") { service.locate() }
                                }
                            )
                        )
                    case .timeout:
                        hintBlock(
                            icon: "clock.badge.exclamationmark",
                            title: "定位超时",
                            message: "室内或信号弱时定位会很慢。可以走到窗边/室外后重新定位。",
                            actions: AnyView(
                                HStack(spacing: 10) {
                                    primaryButton("重新定位") { service.locate() }
                                    secondaryButton("取消") { dismiss() }
                                }
                            )
                        )
                    case .networkUnavailable:
                        hintBlock(
                            icon: "wifi.exclamationmark",
                            title: "网络不可用",
                            message: "网络定位需要联网。请检查网络后重试，或到室外用 GPS 定位。",
                            actions: AnyView(
                                HStack(spacing: 10) {
                                    primaryButton("重新定位") { service.locate() }
                                    secondaryButton("取消") { dismiss() }
                                }
                            )
                        )
                    case .failed(let message):
                        hintBlock(
                            icon: "exclamationmark.triangle.fill",
                            title: "定位失败",
                            message: message,
                            actions: AnyView(
                                HStack(spacing: 10) {
                                    primaryButton("重新定位") { service.locate() }
                                    secondaryButton("取消") { dismiss() }
                                }
                            )
                        )
                    }
                }
                .padding(16)
            }
            .navigationTitle("发送位置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .task { service.locate() }
        .onDisappear { service.stop() }
        .confirmationDialog("选择地图", isPresented: $showMapChooser, titleVisibility: .visible) {
            if case .ready(let fix) = service.state {
                ForEach(MapLauncher.options(latitude: fix.latitude, longitude: fix.longitude,
                                            title: fix.displayDescription, address: fix.address)) { option in
                    Button("\(option.label)（\(option.subtitle)）") { MapLauncher.open(option) }
                }
                Button("复制坐标") {
                    MapLauncher.copyCoordinates(latitude: fix.latitude, longitude: fix.longitude)
                }
            }
            Button("取消", role: .cancel) {}
        }
    }

    // MARK: - 状态区块

    private var locatingBlock: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("正在获取当前位置…")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }

    private func readyBlock(_ fix: LocationFix) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            LocationPreviewCard(fix: fix)

            if fix.coarse {
                Label("当前定位精度较低，位置可能不够准确，可重新定位后再发送。", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                secondaryButton("重新定位") { service.locate() }
                primaryButton("发送当前位置") {
                    onSend(fix)
                    dismiss()
                }
            }

            Button {
                showMapChooser = true
            } label: {
                Label("用地图 App 预览", systemImage: "map")
                    .font(.subheadline)
            }
        }
    }

    private func hintBlock(icon: String, title: String, message: String, actions: AnyView) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon)
                .font(.headline)
                .foregroundStyle(.orange)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            actions
                .padding(.top, 4)
        }
    }

    // MARK: - 按钮

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }

    private func secondaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        openURL(url)
    }
}

/// 轻量位置预览：不使用任何地图瓦片或收费地图服务，只示意定位点在中心。
struct LocationPreviewCard: View {
    let fix: LocationFix

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(.tertiarySystemBackground))
                    .frame(height: 130)
                VStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .fill(Color.accentColor.opacity(0.18))
                            .frame(width: fix.coarse ? 44 : 32, height: fix.coarse ? 44 : 32)
                        Image(systemName: "location.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(Color.accentColor)
                    }
                    Text("定位示意（非地图瓦片）")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Text(fix.displayDescription)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)

            if !fix.address.isEmpty && fix.address != fix.displayDescription {
                Text(fix.address)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("\(fix.coordinatesText) · \(fix.accuracyText) · \(CoordinateSystem.wgs84)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}