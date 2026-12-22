import SafariServices
import SwiftUI

/// 应用内浏览器（SFSafariViewController）。
///
/// 外部 HTTP(S) 链接统一走这里：不跳出 App、保留系统隐私控制，
/// 也满足「不得用 WebView 套壳实现业务页面」的约束——它只用于外部网页。
struct InAppBrowser: UIViewControllerRepresentable {
    let url: URL
    var onFinish: (() -> Void)?

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let configuration = SFSafariViewController.Configuration()
        configuration.entersReaderIfAvailable = false
        let controller = SFSafariViewController(url: url, configuration: configuration)
        controller.delegate = context.coordinator
        controller.preferredControlTintColor = .tintColor
        return controller
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        private let onFinish: (() -> Void)?

        init(onFinish: (() -> Void)?) {
            self.onFinish = onFinish
        }

        func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
            onFinish?()
        }
    }
}

/// 统一的链接打开入口：优先应用内浏览器。
@MainActor
enum LinkRouter {
    static func open(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else { return }
        if scheme == "http" || scheme == "https" {
            NotificationCenter.default.post(name: .aimOpenBrowser, object: url)
        } else if UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
        }
    }
}

extension Notification.Name {
    static let aimOpenBrowser = Notification.Name("aim.openBrowser")
}

/// 全 App 级别的浏览器承载视图。
struct BrowserHost: ViewModifier {
    @State private var url: URL?

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(
                get: { url.map(BrowserTarget.init) },
                set: { if $0 == nil { url = nil } }
            )) { target in
                InAppBrowser(url: target.url, onFinish: { url = nil })
                    .ignoresSafeArea()
            }
            .onReceive(NotificationCenter.default.publisher(for: .aimOpenBrowser)) { notification in
                if let target = notification.object as? URL { url = target }
            }
    }
}

private struct BrowserTarget: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

extension View {
    func browserHost() -> some View { modifier(BrowserHost()) }
}
