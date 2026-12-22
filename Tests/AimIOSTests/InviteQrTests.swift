import XCTest
@testable import ChatIOS

/// 邀请二维码解析 + 邀请展示文案的单元测试。
///
/// 解析规则必须与 AIM SDK Core 的 `qr.ParseInviteToken` 一致：
/// 本地只负责拦掉明显无效的二维码，真实状态仍由 `im.resolveInvite` 决定。
final class InviteQrTests: XCTestCase {

    private let token = String(repeating: "a", count: 43)

    func testAcceptsCanonicalInviteLink() {
        let url = "https://im.alsoapp.com/invite/\(token)/"
        guard case .valid(let parsed, let canonical) = InviteQrParser.parse(url) else {
            return XCTFail("应接受官方邀请链接")
        }
        XCTAssertEqual(parsed, token)
        XCTAssertEqual(canonical, url)
    }

    func testAcceptsInviteLinkWithoutTrailingSlashAndOtherOfficialHosts() {
        for host in ["im.alsoapp.com", "aim.alsoapp.com", "www.alsoapp.com", "alsoapp.com"] {
            let url = "https://\(host)/invite/\(token)"
            XCTAssertEqual(InviteQrParser.parse(url).token, token, "host=\(host)")
        }
    }

    func testAcceptsBareToken() {
        XCTAssertEqual(InviteQrParser.parse(token).token, token)
        XCTAssertEqual(InviteQrParser.parse("  \(token)\n").token, token)
    }

    func testAcceptsPathOnlyForm() {
        XCTAssertEqual(InviteQrParser.parse("/invite/\(token)").token, token)
        XCTAssertNil(InviteQrParser.parse("/invite/\(token)/extra").token)
        XCTAssertNil(InviteQrParser.parse("/invite/\(token)?a=1").token)
    }

    func testRejectsLegacyAndInsecureSchemes() {
        XCTAssertNil(InviteQrParser.parse("aim-qr://invite/\(token)").token)
        XCTAssertNil(InviteQrParser.parse("aim://user/1001").token)
        XCTAssertNil(InviteQrParser.parse("http://im.alsoapp.com/invite/\(token)").token)
        XCTAssertNil(InviteQrParser.parse("//im.alsoapp.com/invite/\(token)").token)
    }

    func testRejectsForeignHostPortAndUserInfo() {
        XCTAssertNil(InviteQrParser.parse("https://evil.com/invite/\(token)").token)
        XCTAssertNil(InviteQrParser.parse("https://im.alsoapp.com:8443/invite/\(token)").token)
        XCTAssertNil(InviteQrParser.parse("https://user@im.alsoapp.com/invite/\(token)").token)
    }

    func testRejectsMalformedTokens() {
        XCTAssertNil(InviteQrParser.parse("https://im.alsoapp.com/invite/short/").token)
        XCTAssertNil(InviteQrParser.parse("").token)
        XCTAssertNil(InviteQrParser.parse("https://im.alsoapp.com/other/\(token)").token)
    }

    func testInvalidResultsCarryReason() {
        guard case .invalid(let reason) = InviteQrParser.parse("aim-qr://invite/\(token)") else {
            return XCTFail("应判定为无效")
        }
        XCTAssertFalse(reason.isEmpty)
        XCTAssertNotNil(InviteQrParser.parse("https://evil.com/x").errorText)
    }

    func testBuildInviteURL() {
        XCTAssertEqual(InviteQrParser.buildInviteURL(token), "https://im.alsoapp.com/invite/\(token)/")
    }

    // MARK: - 展示文案

    func testExpiryDurationLabelUsesCreatedSpan() {
        let createdAt: Int64 = 1_700_000_000_000
        let invite = QrInvite(token: token,
                              inviteURL: InviteQrParser.buildInviteURL(token),
                              expireAt: createdAt + 7 * 24 * 3600 * 1000,
                              createdAt: createdAt)
        // 即使当前时间已经过去很久，也应按配置时长显示 7 天。
        XCTAssertEqual(invite.expiryDurationLabel(), "7 天")

        let permanent = QrInvite(token: token, inviteURL: "u")
        XCTAssertEqual(permanent.expiryDurationLabel(), "永久有效")
        XCTAssertEqual(permanent.expiryStatusLabel(), "永久有效")
    }

    func testUsageAndStatusLabels() {
        let limited = QrInvite(token: token, inviteURL: "u", usageLimit: 10, usageCount: 3)
        XCTAssertEqual(limited.usageLabel(), "已使用 3 / 10 次")
        XCTAssertTrue(limited.isUsable())

        let exhausted = QrInvite(token: token, inviteURL: "u", usageLimit: 10, usageCount: 10, status: InviteState.exhausted)
        XCTAssertEqual(exhausted.statusLabel(), "已用完")
        XCTAssertFalse(exhausted.isUsable())

        XCTAssertEqual(QrInvite(token: token, inviteURL: "u", status: InviteState.revoked).statusLabel(), "已撤销")
        XCTAssertEqual(QrInvite(token: token, inviteURL: "u").approvalLabel(), "无需审核")
    }

    func testExpiredInviteIsNotUsable() {
        let past = Int64(Date().timeIntervalSince1970 * 1000) - 1000
        let invite = QrInvite(token: token, inviteURL: "u", expireAt: past)
        XCTAssertFalse(invite.isUsable())
        XCTAssertEqual(invite.expiryStatusLabel(), "已过期")
    }

    func testGroupInviteConfigDefaults() {
        XCTAssertEqual(GroupInviteConfig.standard.expiry, .sevenDays)
        XCTAssertEqual(GroupInviteConfig.standard.usage, .hundred)
        XCTAssertFalse(GroupInviteConfig.standard.approvalRequired)
        XCTAssertEqual(InviteExpiryOption.thirtyDays.seconds, 30 * 24 * 3600)
        XCTAssertEqual(InviteUsageOption.fiveHundred.limit, 500)
    }
}
