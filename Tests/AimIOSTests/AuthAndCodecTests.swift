import XCTest
@testable import ChatIOS

final class AuthAndCodecTests: XCTestCase {
    // RFC 7636 Appendix B 的标准测试向量
    func testPKCEChallengeMatchesRFCVector() {
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        XCTAssertEqual(PKCE.challenge(for: verifier), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    func testPKCEVerifierLengthWithinRFCBounds() {
        for _ in 0..<10 {
            let verifier = PKCE.makeVerifier()
            XCTAssertGreaterThanOrEqual(verifier.count, 43)
            XCTAssertLessThanOrEqual(verifier.count, 128)
            XCTAssertFalse(verifier.contains("="))
        }
        XCTAssertGreaterThanOrEqual(PKCE.makeVerifier(length: 10).count, 43)
        XCTAssertLessThanOrEqual(PKCE.makeVerifier(length: 500).count, 128)
    }

    func testPKCEParseCallback() {
        let url = URL(string: "com.alsoapp.aim.auth.logto://callback?code=abc&state=xyz")!
        let parsed = PKCE.parseCallback(url)
        XCTAssertEqual(parsed?.code, "abc")
        XCTAssertEqual(parsed?.state, "xyz")
    }

    func testParseCallbackWithoutCodeReturnsNil() {
        let url = URL(string: "com.alsoapp.aim.auth.logto://callback?error=denied")!
        XCTAssertNil(PKCE.parseCallback(url))
    }

    // MARK: - JWT

    private func makeToken(_ payload: [String: Any]) -> String {
        let header = Data(#"{"alg":"HS256","typ":"JWT"}"#.utf8).base64URLEncodedString()
        let body = (try? JSONSerialization.data(withJSONObject: payload))?.base64URLEncodedString() ?? ""
        return "\(header).\(body).signature"
    }

    func testJWTParsesClaims() {
        let token = makeToken(["UserID": "alice", "PlatformID": 5, "exp": 1_800_000_000])
        XCTAssertEqual(JWT.userID(token), "alice")
        XCTAssertEqual(JWT.platformID(token), 5)
        XCTAssertEqual(JWT.expiresAt(token), 1_800_000_000_000)
    }

    func testJWTNormalizesBearerPrefix() {
        let token = makeToken(["UserID": "bob", "exp": 1_800_000_000])
        XCTAssertEqual(JWT.userID("Bearer \(token)"), "bob")
        XCTAssertEqual(JWT.normalize("Bearer  \(token)"), token)
    }

    func testJWTWithGarbageReturnsEmpty() {
        XCTAssertEqual(JWT.userID("not-a-token"), "")
        XCTAssertEqual(JWT.platformID("a.b"), 0)
    }

    // MARK: - 配置

    func testServerEndpointJoin() {
        let config = ServerConfig(apiBaseURL: "https://api.example.com/", webSocketURL: "wss://ws.example.com")
        XCTAssertEqual(config.endpoint("/auth/logto/exchange")?.absoluteString,
                       "https://api.example.com/auth/logto/exchange")
        XCTAssertTrue(config.isSecure)
    }

    func testInsecureConfigDetected() {
        let config = ServerConfig(apiBaseURL: "http://192.168.0.105:10002", webSocketURL: "ws://192.168.0.105:10001")
        XCTAssertFalse(config.isSecure)
        XCTAssertEqual(config.endpoint("/auth/devices")?.absoluteString,
                       "http://192.168.0.105:10002/auth/devices")
    }

    func testDeviceIDFormatIsAccepted() {
        XCTAssertTrue(DeviceIdentity.isAllowed("ios-1234abcd"))
        XCTAssertFalse(DeviceIdentity.isAllowed("short"))
        XCTAssertFalse(DeviceIdentity.isAllowed("has space 123"))
    }

    // MARK: - 发送草稿编码

    func testOutgoingDraftEncodesOnlyRelevantFields() throws {
        let draft = OutgoingDraft.text("hello")
        let data = try JSONEncoder().encode(draft)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["type"] as? String, "text")
        XCTAssertEqual(json["text"] as? String, "hello")
        XCTAssertNil(json["path"])
        XCTAssertNil(json["snapshotPath"])
    }

    func testImageDraftCarriesPath() throws {
        let draft = OutgoingDraft.image(path: "/tmp/a.jpg")
        let data = try JSONEncoder().encode(draft)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["type"] as? String, "image")
        XCTAssertEqual(json["path"] as? String, "/tmp/a.jpg")
    }

    // MARK: - 错误语义

    func testAuthFailureDetection() {
        XCTAssertTrue(AimError(code: 1501, message: "token expired").isAuthFailure)
        XCTAssertTrue(AimError(kind: .auth, message: "需要登录").isAuthFailure)
        XCTAssertFalse(AimError(code: 1001, kind: .sdk, message: "参数错误").isAuthFailure)
    }

    func testDisplayMessageHidesRawJSON() {
        let error = AimError(kind: .sdk, message: #"{"code":1,"msg":"internal"}"#)
        XCTAssertFalse(error.displayMessage.contains("{"))
    }
}
