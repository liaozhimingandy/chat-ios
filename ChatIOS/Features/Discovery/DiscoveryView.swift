import AVFoundation
import CoreImage.CIFilterBuiltins
import SwiftUI

/// 扫码结果。
enum ScanResult {
    case user(String)
    case qrLogin(String)
    case text(String)
}

struct DiscoveryView: View {
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var auth: AuthRepository

    @State private var showScanner = false
    @State private var showMyQR = false
    @State private var scanError: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        showScanner = true
                    } label: {
                        SettingsRow(title: "扫一扫", subtitle: "扫码添加好友 / 确认网页登录", icon: "qrcode.viewfinder", iconTint: .blue)
                    }
                    Button {
                        showMyQR = true
                    } label: {
                        SettingsRow(title: "我的二维码", subtitle: "让别人扫码加你为好友", icon: "qrcode", iconTint: .green)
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
            .sheet(isPresented: $showScanner) {
                ScannerSheet { result in
                    showScanner = false
                    handle(result)
                }
            }
            .sheet(isPresented: $showMyQR) {
                if let session = auth.session {
                    MyQRCodeView(userID: session.userID, name: session.nickname.isEmpty ? session.userID : session.nickname)
                }
            }
        }
    }

    private func handle(_ result: ScanResult) {
        switch result {
        case .user(let userID):
            UIPasteboard.general.string = userID
            env.toast = "已复制 userID：\(userID)"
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

struct MyQRCodeView: View {
    @Environment(\.dismiss) private var dismiss
    let userID: String
    let name: String

    private var payload: String { "aim://user/\(userID)" }

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                AvatarView(url: "", name: name, size: 64)
                Text(name).font(.headline)
                Text(userID).font(.footnote).foregroundStyle(.secondary)

                if let image = QRCodeRenderer.image(for: payload) {
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 220, height: 220)
                        .padding(14)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else {
                    Text("二维码生成失败").font(.footnote).foregroundStyle(.secondary)
                }

                Text("对方用 AIM 扫一扫即可添加你")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.top, 24)
            .navigationTitle("我的二维码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

enum QRCodeRenderer {
    static func image(for text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        let context = CIContext()
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

/// 扫码页。
///
/// 只做「识别 + 把内容交给调用方」，不做任何业务判断：
/// user 链接 → 添加好友；qr_login token → 交给服务端确认登录；其它 → 当作链接/文本。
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
        if code.hasPrefix("aim://user/") {
            onResult(.user(String(code.dropFirst("aim://user/".count))))
            dismiss()
        } else if code.hasPrefix("http") {
            onResult(.text(code))
            dismiss()
        } else {
            onResult(.qrLogin(code))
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
