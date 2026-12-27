import XCTest
@testable import ChatIOS

final class ConversationIDsTests: XCTestCase {
    private let sep = ConversationIDs.separator

    func testDirectIDIsOrderIndependent() {
        XCTAssertEqual(ConversationIDs.direct("bob", "alice"), ConversationIDs.direct("alice", "bob"))
        XCTAssertEqual(ConversationIDs.direct("alice", "bob"), "si_alice\(sep)bob")
    }

    func testDirectIDWithRealUserIDs() {
        // 真实 user_id 带 u_ 前缀，1.1 用 $ 分隔后才能无歧义解析。
        let a = "u_0192f3a4b5c607d8e9f0011223344556"
        let b = "u_0192f3a4b5c607d8e9f0011223344600"
        let id = ConversationIDs.direct(a, b)
        XCTAssertEqual(id, "si_\(a)\(sep)\(b)")
        XCTAssertEqual(ConversationIDs.peer(of: id, me: a), b)
        XCTAssertEqual(ConversationIDs.peer(of: id, me: b), a)
        XCTAssertEqual(ConversationIDs.peer(of: id, me: "u_other"), "")
    }

    func testGroupID() {
        XCTAssertEqual(ConversationIDs.group("g_100"), "sg_g_100")
        XCTAssertTrue(ConversationIDs.isGroup("sg_g_100"))
        XCTAssertFalse(ConversationIDs.isGroup("si_a\(sep)b"))
        XCTAssertEqual(ConversationIDs.groupID(of: "sg_g_100"), "g_100")
    }

    func testPeerResolutionHandlesUnderscoreUserIDs() {
        let id = ConversationIDs.direct("demo_probe_a", "demo_probe_b")
        XCTAssertEqual(ConversationIDs.peer(of: id, me: "demo_probe_a"), "demo_probe_b")
        XCTAssertEqual(ConversationIDs.peer(of: id, me: "demo_probe_b"), "demo_probe_a")
    }

    func testLegacyIDIsRejected() {
        // 1.0 的 si_<a>_<b> 无法无歧义解析，必须返回空，让调用方改用会话记录。
        XCTAssertEqual(ConversationIDs.peer(of: "si_demo_probe_a_demo_probe_b", me: "demo_probe_a"), "")
    }

    func testPeerOfGroupIsEmpty() {
        XCTAssertEqual(ConversationIDs.peer(of: "sg_123", me: "alice"), "")
    }

    func testResolveMessageConversationID() {
        let mine = ChatMessage(clientMsgID: "c1", sendID: "alice", recvID: "bob", sessionType: 1)
        XCTAssertEqual(ConversationIDResolver.resolve(message: mine, me: "alice"), "si_alice\(sep)bob")

        let incoming = ChatMessage(clientMsgID: "c2", sendID: "carol", recvID: "alice", sessionType: 1)
        XCTAssertEqual(ConversationIDResolver.resolve(message: incoming, me: "alice"), "si_alice\(sep)carol")

        let group = ChatMessage(clientMsgID: "c3", sendID: "carol", groupID: "g1", sessionType: 3)
        XCTAssertEqual(ConversationIDResolver.resolve(message: group, me: "alice"), "sg_g1")
    }
}