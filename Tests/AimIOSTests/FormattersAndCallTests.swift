import XCTest
@testable import ChatIOS

final class FormattersAndCallTests: XCTestCase {
    func testDurationFormatting() {
        XCTAssertEqual(Formatters.duration(0), "0″")
        XCTAssertEqual(Formatters.duration(45), "45″")
        XCTAssertEqual(Formatters.duration(65), "1:05")
        XCTAssertEqual(Formatters.duration(3725), "1:02:05")
    }

    func testClockFormatting() {
        XCTAssertEqual(Formatters.clock(0), "00:00")
        XCTAssertEqual(Formatters.clock(75), "01:15")
        XCTAssertEqual(Formatters.clock(-10), "00:00")
    }

    func testFileSizeFormatting() {
        XCTAssertEqual(Formatters.fileSize(0), "0 B")
        XCTAssertEqual(Formatters.fileSize(512), "512 B")
        XCTAssertEqual(Formatters.fileSize(2048), "2.0 KB")
        XCTAssertEqual(Formatters.fileSize(5 * 1024 * 1024), "5.0 MB")
    }

    func testMemberSummary() {
        XCTAssertEqual(Formatters.memberSummary(["A", "B"], total: 2), "A、B")
        XCTAssertTrue(Formatters.memberSummary(["A", "B", "C", "D", "E"], total: 9).contains("等 9 人"))
        XCTAssertEqual(Formatters.memberSummary([], total: 3), "3 人")
    }

    func testCallSessionOnlyCountsAfterAnswer() {
        var session = CallSession(callID: "c1", video: true, outgoing: true)
        XCTAssertFalse(session.isConnected)
        XCTAssertEqual(session.elapsedSeconds(), 0)

        session.connectedAtMs = 1_000_000
        session.endedAtMs = 1_065_000
        XCTAssertTrue(session.isConnected)
        XCTAssertEqual(session.elapsedSeconds(), 65)
    }

    func testCallHistoryEntryRoundTrip() throws {
        let entry = CallHistoryEntry(callID: "c1", peerID: "bob", peerName: "Bob", video: true,
                                     outgoing: false, groupCall: false, status: "completed",
                                     startedAt: 1, endedAt: 2, durationSeconds: 30, endReason: "hangup")
        let data = try JSONEncoder().encode(entry)
        let decoded = try JSONDecoder().decode(CallHistoryEntry.self, from: data)
        XCTAssertEqual(entry, decoded)
    }

    func testMessageStatusOnlyThreeStates() {
        XCTAssertEqual([MessageStatus.sending, MessageStatus.sent, MessageStatus.failed], [1, 2, 3])
    }

    func testEmptyMessagePreview() {
        let message = ChatMessage(clientMsgID: "c", contentType: ContentTypes.text, content: "")
        XCTAssertEqual(message.preview, "")
    }

    func testGroupMemberRoleLabels() {
        XCTAssertEqual(GroupMember(groupID: "g", userID: "a", roleLevel: 100).roleLabel, "群主")
        XCTAssertEqual(GroupMember(groupID: "g", userID: "a", roleLevel: 60).roleLabel, "管理员")
        XCTAssertEqual(GroupMember(groupID: "g", userID: "a", roleLevel: 20).roleLabel, "成员")
    }

    func testCallRingbackOnlyPlaysForWaitingOutgoingCall() {
        func play(
            outgoing: Bool = true,
            phaseIsOutgoing: Bool = true,
            connected: Bool = false,
            callID: String = "call-1",
            notifications: Bool = true,
            ringtone: Bool = true,
            volume: Float = 0.5
        ) -> Bool {
            CallRingbackPolicy.shouldPlay(
                outgoing: outgoing,
                phaseIsOutgoing: phaseIsOutgoing,
                connected: connected,
                callID: callID,
                notificationsEnabled: notifications,
                ringtoneEnabled: ringtone,
                outputVolume: volume
            )
        }

        XCTAssertTrue(play())
        XCTAssertFalse(play(outgoing: false))
        XCTAssertFalse(play(phaseIsOutgoing: false))
        XCTAssertFalse(play(connected: true))
        XCTAssertFalse(play(callID: ""))
        XCTAssertFalse(play(notifications: false))
        XCTAssertFalse(play(ringtone: false))
        XCTAssertFalse(play(volume: 0))
    }

    func testGroupCallSnapshotDecodesStartedAtForCallerAnswerDetection() throws {
        let json = """
        {
          "callID": "call-group",
          "groupID": "g1",
          "roomName": "room-1",
          "callType": 1,
          "initiatorID": "u1",
          "businessState": 1,
          "businessStateName": "active",
          "maxParticipants": 9,
          "occupiedParticipants": 1,
          "startedAt": 1798464494143,
          "selfState": 1,
          "selfStateName": "joined",
          "mediaState": "",
          "localAudioEnabled": true,
          "localVideoEnabled": false,
          "participants": []
        }
        """
        let snapshot = try JSONDecoder().decode(GroupCallSnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(snapshot.startedAt, 1798464494143)
        XCTAssertEqual(snapshot.businessState, 1)
    }
}
