import AVFoundation
import SwiftUI
import UIKit

/// 扫码结果。
enum ScanResult {
    case user(String)
    /// AIM 邀请（token）：交给邀请确认页 resolve 后再决定加好友 / 入群。
    case invite(String)
    case qrLogin(String)
    case text(String)
}

/// sheet(item:) 需要一个 Identifiable 载体。
struct InvitePayload: Identifiable {
    let id = UUID()
    let token: String
}

struct DiscoveryView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var auth: AuthRepository
    @EnvironmentObject private var settings: AppSettings

    @State private var showScanner = false
    @State private var showMyQR = false
    @State private var scanError: String?
    @State private var invitePayload: InvitePayload?

    private var showScan: Bool { !settings.isDiscoveryHidden(DiscoveryManageView.scanKey) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if showScan {
                        Button {
                            showScanner = true
                        } label: {
                            SettingsRow(title: "扫一扫", subtitle: "扫码添加好友 / 确认网页登录", icon: "qrcode.viewfinder", iconTint: .blue)
                        }
                    }
                    Button {
                        showMyQR = true
                    } label: {
                        SettingsRow(title: "我的二维码", subtitle: "让别人扫码加你为好友", icon: "qrcode", iconTint: .green)
                    }
                } footer: {
                    if !showScan {
                        Text("扫一扫已在「设置 → 通用 → 发现页管理」中关闭。")
                    }
                }

                Section("链接") {
                    Button {
                        LinkRouter.open("https://alsoapp.com")
                    } label: {
                        SettingsRow(title: "打开官方主页", subtitle: "使用应用内浏览器", icon: "safari", iconTint: .teal)
                    }
                }

                if let scanError {
                    Section {
                        Text(scanError).font(.footnote).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("发现")
            .aimListContainer()
            .sheet(isPresented: $showScanner) {
                ScannerSheet { result in
                    showScanner = false
                    handle(result)
                }
            }
            .sheet(isPresented: $showMyQR) {
                if let session = auth.session {
                    MyQRCodeView(userID: session.userID,
                                 name: session.nickname.isEmpty ? session.userID : session.nickname,
                                 faceURL: session.faceURL,
                                 userName: session.userName)
                }
            }
            .sheet(item: $invitePayload) { payload in
                InvitePreviewView(tokenOrURL: payload.token) { text in
                    env.toast = text
                }
                .environmentObject(env)
                .environmentObject(auth)
            }
        }
    }

    private func handle(_ result: ScanResult) {
        switch result {
        case .user(let userID):
            UIPasteboard.general.string = userID
            env.toast = "已复制 userID：\(userID)"
        case .invite(let token):
            scanError = nil
            invitePayload = InvitePayload(token: token)
        case .qrLogin(let content):
            Task { await confirmQrLogin(content) }
        case .text(let text):
            if text.hasPrefix("http") {
                LinkRouter.open(text)
            } else {
                env.toast = text
            }
        }
    }

    private func confirmQrLogin(_ content: String) async {
        do {
            let target = try await auth.scanQrLogin(qrContent: content)
            let status = try await auth.confirmQrLogin(target, approve: true)
            env.toast = status.isEmpty ? "已确认网页登录" : "网页登录状态：\(status)"
        } catch {
            scanError = error.asAimError.displayMessage
        }
    }
}

/// 扫码页。
///
/// 只做「识别 + 把内容交给调用方」，不做业务判断：
/// AIM 邀请链接/裸 token → 邀请确认页；qr_login token → 交给服务端确认登录；其它 → 当作链接/文本。
struct ScannerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onResult: (ScanResult) -> Void

    @State private var permissionDenied = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            ZStack {
                if permissionDenied {
                    VStack(spacing: 12) {
                        Image(systemName: "camera.metering.unknown").font(.largeTitle).foregroundStyle(.secondary)
                        Text("没有摄像头权限").font(.headline)
                        Text("请到 设置 → AIM → 相机 中开启后重试")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                        Button("前往系统设置") {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding()
                } else {
                    QRScannerView(
                        onCode: { code in
                            handle(code)
                        },
                        onPermissionDenied: { permissionDenied = true },
                        onError: { error = $0 }
                    )
                    .ignoresSafeArea()
                    scanOverlay
                }
            }
            .navigationTitle("扫一扫")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private var scanOverlay: some View {
        VStack {
            Spacer()
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.white.opacity(0.9), lineWidth: 3)
                .frame(width: 240, height: 240)
                .overlay(
                    VStack {
                        Spacer()
                        Text("将二维码放入框内")
                            .font(.footnote)
                            .foregroundStyle(.white)
                            .padding(.bottom, 8)
                    }
                )
            if let error {
                Text(error).font(.footnote).foregroundStyle(.white).padding(.top, 8)
            }
            Spacer()
        }
    }

    private func handle(_ code: String) {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        if case .valid(let token, _) = InviteQrParser.parse(trimmed) {
            // AIM 邀请二维码：交给邀请确认页去 resolve（有效期、撤销、次数由服务端判断）。
            onResult(.invite(token))
            dismiss()
        } else if trimmed.hasPrefix("aim://user/") {
            onResult(.user(String(trimmed.dropFirst("aim://user/".count))))
            dismiss()
        } else if trimmed.hasPrefix("http") {
            onResult(.text(trimmed))
            dismiss()
        } else {
            onResult(.qrLogin(trimmed))
            dismiss()
        }
    }
}

/// AVFoundation 扫码视图（原生相机，不使用 WebView）。
struct QRScannerView: UIViewControllerRepresentable {
    var onCode: (String) -> Void
    var onPermissionDenied: () -> Void
    var onError: (String) -> Void

    func makeUIViewController(context: Context) -> ScannerViewController {
        let controller = ScannerViewController()
        controller.onCode = onCode
        controller.onPermissionDenied = onPermissionDenied
        controller.onError = onError
        return controller
    }

    func updateUIViewController(_ uiViewController: ScannerViewController, context: Context) {}
}

final class ScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?
    var onPermissionDenied: (() -> Void)?
    var onError: ((String) -> Void)?

    private let session = AVCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var hasReported = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        configure()
    }

    private func configure() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            setupSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    if granted { self?.setupSession() } else { self?.onPermissionDenied?() }
                }
            }
        default:
            onPermissionDenied?()
        }
    }

    private func setupSession() {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            onError?("无法访问摄像头")
            return
        }
        session.addInput(input)

        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else {
            onError?("无法初始化扫码输出")
            return
        }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr, .ean13, .code128, .pdf417]

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.frame = view.bounds
        layer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(layer)
        previewLayer = layer

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.session.startRunning()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if session.isRunning {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.session.stopRunning()
            }
        }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput,
                        didOutput metadataObjects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        guard !hasReported,
              let object = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let value = object.stringValue else { return }
        hasReported = true
        session.stopRunning()
        onCode?(value)
    }
}
