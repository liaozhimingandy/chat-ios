import XCTest
@testable import ChatIOS

final class ConversationIDsTests: XCTestCase {
    func testDirectIDIsOrderIndependent() {
        XCTAssertEqual(ConversationIDs.direct("bob", "alice"), ConversationIDs.direct("alice", "bob"))
        XCTAssertEqual(ConversationIDs.direct("alice", "bob"), "si_alice_bob")
    }

    func testGroupID() {
        XCTAssertEqual(ConversationIDs.group("g_100"), "sg_g_100")
        XCTAssertTrue(ConversationIDs.isGroup("sg_g_100"))
        XCTAssertFalse(ConversationIDs.isGroup("si_a_b"))
        XCTAssertEqual(ConversationIDs.groupID(of: "sg_g_100"), "g_100")
    }

    func testPeerResolutionHandlesUnderscoreUserIDs() {
        XCTAssertEqual(ConversationIDs.peer(of: "si_demo_probe_a_demo_probe_b", me: "demo_probe_a"), "demo_probe_b")
        XCTAssertEqual(ConversationIDs.peer(of: "si_demo_probe_a_demo_probe_b", me: "demo_probe_b"), "demo_probe_a")
    }

    func testPeerResolutionFallbackWithoutKnownMe() {
        XCTAssertEqual(ConversationIDs.peer(of: "si_alice_bob", me: ""), "bob")
    }

    func testPeerOfGroupIsEmpty() {
        XCTAssertEqual(ConversationIDs.peer(of: "sg_123", me: "alice"), "")
    }

    func testResolveMessageConversationID() {
        let mine = ChatMessage(clientMsgID: "c1", sendID: "alice", recvID: "bob", sessionType: 1)
        XCTAssertEqual(ConversationIDResolver.resolve(message: mine, me: "alice"), "si_alice_bob")

        let incoming = ChatMessage(clientMsgID: "c2", sendID: "carol", recvID: "alice", sessionType: 1)
        XCTAssertEqual(ConversationIDResolver.resolve(message: incoming, me: "alice"), "si_alice_carol")

        let group = ChatMessage(clientMsgID: "c3", sendID: "carol", groupID: "g1", sessionType: 3)
        XCTAssertEqual(ConversationIDResolver.resolve(message: group, me: "alice"), "sg_g1")
    }
}
