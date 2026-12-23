import XCTest
@testable import ChatIOS

final class MessageContentTests: XCTestCase {
    private func message(_ type: Int, _ content: String) -> ChatMessage {
        ChatMessage(clientMsgID: "c", contentType: type, content: content)
    }

    func testPlainText() {
        let body = MessageContent.decode(message(ContentTypes.text, "你好"))
        XCTAssertEqual(body, .text("你好"))
    }

    func testTextWrappedInContentObject() {
        let body = MessageContent.decode(message(ContentTypes.text, #"{"content":"嵌套文本"}"#))
        XCTAssertEqual(body, .text("嵌套文本"))
    }

    func testBase64EncodedJSON() {
        let payload = #"{"content":"来自Base64"}"#
        let encoded = Data(payload.utf8).base64EncodedString()
        let body = MessageContent.decode(message(ContentTypes.text, encoded))
        XCTAssertEqual(body, .text("来自Base64"))
    }

    func testPictureElem() {
        let json = #"{"pictureElem":{"sourcePicture":{"url":"https://cdn/x.jpg","width":800,"height":600},"snapshotUrl":"https://cdn/thumb.jpg"}}"#
        let body = MessageContent.decode(message(ContentTypes.picture, json))
        guard case .image(let url, let thumb, let width, let height, _) = body else {
            return XCTFail("应解析为图片消息")
        }
        XCTAssertEqual(url, "https://cdn/x.jpg")
        XCTAssertEqual(thumb, "https://cdn/thumb.jpg")
        XCTAssertEqual(width, 800)
        XCTAssertEqual(height, 600)
    }

    func testVoiceElem() {
        let json = #"{"soundElem":{"sourceUrl":"https://cdn/v.m4a","duration":12}}"#
        XCTAssertEqual(MessageContent.decode(message(ContentTypes.voice, json)), .voice(url: "https://cdn/v.m4a", duration: 12))
    }

    func testFileElem() {
        let json = #"{"fileElem":{"fileUrl":"https://cdn/f.pdf","fileName":"报告.pdf","fileSize":2048,"fileType":"application/pdf"}}"#
        XCTAssertEqual(MessageContent.decode(message(ContentTypes.file, json)),
                       .file(url: "https://cdn/f.pdf", name: "报告.pdf", size: 2048, mime: "application/pdf"))
    }

    func testCallRecord() {
        let json = #"{"callID":"c1","callType":"video","status":"completed","outgoing":true,"duration":65}"#
        let body = MessageContent.decode(message(ContentTypes.videoCall, json))
        guard case .callRecord(let id, let video, _, let outgoing, let duration, _) = body else {
            return XCTFail("应解析为通话记录")
        }
        XCTAssertEqual(id, "c1")
        XCTAssertTrue(video)
        XCTAssertTrue(outgoing)
        XCTAssertEqual(duration, 65)
    }

    func testNoticeType() {
        let body = MessageContent.decode(message(2101, "{}"))
        guard case .notice(let label, _) = body else { return XCTFail("应解析为通知") }
        XCTAssertEqual(label, "消息已撤回")
    }

    func testQuotePreviewUsesShortText() {
        let json = #"{"text":"收到","quoteMessage":{"contentType":101,"content":"原消息"}}"#
        let body = MessageContent.decode(message(ContentTypes.quote, json))
        guard case .quote(let text, _, let quoted) = body else { return XCTFail("应解析为引用消息") }
        XCTAssertEqual(text, "收到")
        XCTAssertEqual(quoted, "原消息")
        XCTAssertEqual(body.shortText, "收到")
    }

    func testUnsupportedType() {
        let body = MessageContent.decode(message(9999, "raw"))
        XCTAssertEqual(body.shortText, "raw")
    }

    func testChatMessageFromSDKJSONNormalizesSeconds() {
        let sendTime = 1_700_000_000
        let json: [String: Any] = [
            "clientMsgID": "c1",
            "sendID": "alice",
            "recvID": "bob",
            "contentType": 101,
            "content": #"{"content":"hi"}"#,
            "sendTime": sendTime,
        ]
        let parsed = ChatMessage(json: json)
        XCTAssertNotNil(parsed)
        XCTAssertEqual(parsed?.sendTime, Int64(sendTime) * 1000)
    }

    func testRevokedNoticeTextHidesJSON() {
        let msg = ChatMessage(clientMsgID: "c", sendID: "alice", contentType: 2101,
                              content: #"{"detail":"{\"revokerID\":\"alice\"}"}"#)
        let text = MessageContent.revokedNoticeText(msg, me: "alice", isGroup: false)
        XCTAssertFalse(text.contains("{"))
        XCTAssertTrue(text.contains("撤回"))
    }

    func testConversationPreviewForMedia() {
        XCTAssertEqual(ConversationsViewModel.preview(#"{"pictureElem":{"sourcePicture":{"url":"u"}}}"#), "[图片]")
        XCTAssertEqual(ConversationsViewModel.preview("普通文本"), "普通文本")
    }

    func testAtTextStructuredMentions() {
        let json = #"{"text":"你好 @张三 和 @所有人","mentions":[{"type":"user","userID":"u1","displayName":"张三","start":3,"length":3,"order":0},{"type":"all","userID":"AtAllTag","displayName":"所有人","start":9,"length":4,"order":1}],"atUserList":["u1","AtAllTag"]}"#
        let body = MessageContent.decode(message(ContentTypes.atText, json))
        guard case .atText(let text, let mentions, _, _) = body else {
            return XCTFail("应解析为 atText")
        }
        XCTAssertEqual(text, "你好 @张三 和 @所有人")
        XCTAssertEqual(mentions.count, 2)
        XCTAssertEqual(mentions[0].userID, "u1")
        XCTAssertEqual(mentions[0].start, 3)
        XCTAssertEqual(mentions[0].length, 3)
        XCTAssertTrue(mentions[1].isAll)
        XCTAssertTrue(body.mentions(userID: "u1"))
        XCTAssertTrue(body.mentions(userID: "other"))
    }

    func testAtTextUTF16OffsetAndLegacyFallback() {
        let json = #"{"text":"😀 @李四 看下","atUserList":["u2"],"atUsersInfo":[{"atUserID":"u2","groupNickname":"李四"}]}"#
        let body = MessageContent.decode(message(ContentTypes.atText, json))
        guard case .atText(_, let mentions, _, _) = body else {
            return XCTFail("应解析为 atText")
        }
        XCTAssertEqual(mentions.count, 1)
        XCTAssertEqual(mentions[0].userID, "u2")
        XCTAssertEqual(mentions[0].displayName, "李四")
        XCTAssertEqual(mentions[0].start, 3)
        XCTAssertEqual(mentions[0].length, 3)
    }

    func testConversationMentionLabel() {
        var item = ConversationItem(conversationID: "g:1", isGroup: true, title: "群")
        item.groupAtType = 1
        XCTAssertEqual(item.mentionLabel, "[有人@我]")
        item.groupAtType = 2
        XCTAssertEqual(item.mentionLabel, "[@所有人]")
        item.groupAtType = 3
        XCTAssertEqual(item.mentionLabel, "[有人@我]")
        item.groupAtType = 0
        XCTAssertTrue(item.mentionLabel.isEmpty)
    }
}
