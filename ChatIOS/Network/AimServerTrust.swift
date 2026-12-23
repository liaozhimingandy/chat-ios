import Foundation
import Security

/// HTTPS 证书校验：系统 CA + App 内置根证书（Resources/root.crt，来源 chat/ca/root.crt）。
/// 保持域名、有效期与证书链校验，不跳过 TLS，也不信任所有证书。
final class AimServerTrustDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
    static let shared = AimServerTrustDelegate()

    private let anchors: [SecCertificate] = {
        guard let url = Bundle.main.url(forResource: "root", withExtension: "crt"),
              let data = try? Data(contentsOf: url),
              let cert = SecCertificateCreateWithData(nil, data as CFData)
        else { return [] }
        return [cert]
    }()

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust
        else {
            completionHandler(.performDefaultHandling, nil)
            return
        }

        if SecTrustEvaluateWithError(trust, nil) {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }

        if !anchors.isEmpty {
            SecTrustSetAnchorCertificates(trust, anchors as CFArray)
            SecTrustSetAnchorCertificatesOnly(trust, false)
            if SecTrustEvaluateWithError(trust, nil) {
                completionHandler(.useCredential, URLCredential(trust: trust))
                return
            }
        }

        completionHandler(.cancelAuthenticationChallenge, nil)
    }
}