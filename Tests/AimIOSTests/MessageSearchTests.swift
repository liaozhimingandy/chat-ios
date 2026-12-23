import XCTest
@testable import ChatIOS

/// 聊天记录搜索的本地过滤规则测试。
///
/// 这些规则决定「搜索能不能搜到」和「筛选是否准」，而消息解析本身已在
/// `MessageContentTests` 覆盖，所以这里只关心 searchableText / matches 的口径。
final class MessageSearchTests: XCTestCase {

    private func message(contentType: Int, content: String) -> ChatMessage {
        ChatMessage(clientMsgID: UUID().uuidString,
                    sendID: "me",
                    recvID: "peer",
                    contentType: contentType,
                    content: content)
    }

    func testTextMessageSearchableTextIsBody() {
        let msg = message(contentType: ContentTypes.text, content: "周五下午三点开会")
        XCTAssertEqual(msg.searchableText, "周五下午三点开会")
        XCTAssertTrue(msg.matches(.all))
        XCTAssertFalse(msg.containsLink)
    }

    func testFileMessageUsesFileNameInsteadOfRawJSON() {
        let content = "{\"fileName\":\"季度报告.pdf\",\"fileSize\":20480,\"fileUrl\":\"file:///tmp/a.pdf\"}"
        let msg = message(contentType: ContentTypes.file, content: content)
        XCTAssertEqual(msg.searchableText, "季度报告.pdf")
        XCTAssertTrue(msg.matches(.file))
        XCTAssertFalse(msg.matches(.media))
        XCTAssertFalse(msg.matches(.link), "本地文件路径不能被当成外链")
    }

    func testImageMessageMatchesMediaFilter() {
        let content = "{\"sourceUrl\":\"https://file.aim.alsoapp.com/a.jpg\",\"fileName\":\"合影.jpg\"}"
        let msg = message(contentType: ContentTypes.picture, content: content)
        XCTAssertTrue(msg.matches(.media))
        XCTAssertFalse(msg.matches(.file))
    }

    func testVoiceMessageDegradesToLabel() {
        let msg = message(contentType: ContentTypes.voice, content: "{\"duration\":8,\"sourceUrl\":\"x\"}")
        XCTAssertEqual(msg.searchableText, "语音")
    }

    func testLinkFilterMatchesHttpText() {
        let msg = message(contentType: ContentTypes.text, content: "看这个 https://example.com/a 很详细")
        XCTAssertTrue(msg.containsLink)
        XCTAssertTrue(msg.matches(.link))
    }

    func testHighlightKeepsOriginalText() {
        let msg = message(contentType: ContentTypes.text, content: "明天开会对齐排期")
        let attributed = msg.highlighted("开会")
        XCTAssertEqual(String(attributed.characters), "明天开会对齐排期")
    }

    func testHighlightWithoutKeywordKeepsText() {
        let msg = message(contentType: ContentTypes.text, content: "普通消息")
        XCTAssertEqual(String(msg.highlighted("").characters), "普通消息")
        XCTAssertEqual(String(msg.highlighted("不存在").characters), "普通消息")
    }

    func testHistoryFilterLabelsAreStable() {
        XCTAssertEqual(HistoryFilter.all.label, "全部")
        XCTAssertEqual(HistoryFilter.media.label, "图片视频")
        XCTAssertEqual(HistoryFilter.file.label, "文件")
        XCTAssertEqual(HistoryFilter.link.label, "链接")
        XCTAssertEqual(HistoryFilter.allCases.count, 4)
    }
}
