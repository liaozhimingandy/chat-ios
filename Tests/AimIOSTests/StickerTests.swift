import XCTest
@testable import ChatIOS

final class StickerTests: XCTestCase {
    func testDecodeStructuredStickerEnvelope() {
        let payload = """
        {"customType":"sticker","schema":1,"packID":"aim_daily_01","stickerID":"s01","assetID":"aim_daily_01_s01","format":"png","thumbnail":"aim_daily_01/s01_thumb.png","altText":"你好","version":2}
        """
        let envelope: [String: Any] = [
            "data": payload,
            "extension": "sticker",
            "description": "[表情]",
        ]
        let data = try! JSONSerialization.data(withJSONObject: envelope)
        let content = String(data: data, encoding: .utf8)!
        let message = ChatMessage(clientMsgID: "c1", contentType: ContentTypes.custom, content: content)
        guard case .sticker(let body) = message.body else {
            return XCTFail("expected sticker body")
        }
        XCTAssertEqual(body.assetID, "aim_daily_01_s01")
        XCTAssertEqual(body.packID, "aim_daily_01")
        XCTAssertEqual(body.stickerID, "s01")
        XCTAssertEqual(body.format, "png")
        XCTAssertEqual(body.altText, "你好")
        XCTAssertEqual(body.version, 2)
        XCTAssertTrue(body.hasStableAsset)
        XCTAssertFalse(body.animated)
    }

    func testDecodeLegacySticker() {
        let message = ChatMessage(
            clientMsgID: "c2",
            contentType: ContentTypes.custom,
            content: "{\"customType\":\"sticker\",\"url\":\"https://example.com/a.png\"}"
        )
        guard case .sticker(let body) = message.body else {
            return XCTFail("expected legacy sticker body")
        }
        XCTAssertEqual(body.url, "https://example.com/a.png")
        XCTAssertFalse(body.hasStableAsset)
    }

    func testUnknownCustomDoesNotCrash() {
        let message = ChatMessage(
            clientMsgID: "c3",
            contentType: ContentTypes.custom,
            content: "{\"customType\":\"other\",\"data\":\"opaque\"}"
        )
        if case .unsupported = message.body { return }
        XCTFail("unknown custom payload should degrade to unsupported")
    }

    func testOutgoingStickerDraftCarriesNoTemporaryURL() throws {
        let payload = StickerPayload(
            packID: "aim_pets_01", stickerID: "s01", assetID: "aim_pets_01_s01",
            format: "gif", thumbnail: "aim_pets_01/s01_thumb.png", altText: "猫猫", version: 1
        )
        let draft = OutgoingDraft.sticker(payload: payload)
        let encoded = try JSONEncoder().encode(draft)
        let dict = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        XCTAssertEqual(dict["type"] as? String, "sticker")
        let sticker = dict["sticker"] as? [String: Any]
        XCTAssertEqual(sticker?["assetID"] as? String, "aim_pets_01_s01")
        XCTAssertEqual((sticker?["url"] as? String) ?? "", "")
    }
}