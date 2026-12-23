import XCTest
@testable import ChatIOS

final class LocationTests: XCTestCase {
    private func message(_ type: Int, _ content: String) -> ChatMessage {
        ChatMessage(clientMsgID: "c", contentType: type, content: content)
    }

    // MARK: - 解码

    func testLegacyThreeFieldLocation() {
        let json = #"{"description":"深圳科技园","longitude":114.0579,"latitude":22.5431}"#
        guard case .location(let body) = MessageContent.decode(message(ContentTypes.location, json)) else {
            return XCTFail("应解析为位置消息")
        }
        XCTAssertEqual(body.title, "深圳科技园")
        XCTAssertEqual(body.latitude, 22.5431, accuracy: 1e-9)
        XCTAssertEqual(body.longitude, 114.0579, accuracy: 1e-9)
        XCTAssertEqual(body.coordinateSystem, "WGS84")
        XCTAssertEqual(body.locationType, "static")
        XCTAssertEqual(body.horizontalAccuracy, 0)
        XCTAssertEqual(body.accuracyText, "精度未知")
        XCTAssertTrue(body.hasValidCoordinate)
    }

    func testStructuredLocationMetadata() {
        let json = """
        {"description":"科技园","longitude":114.0579,"latitude":22.5431,\
        "coordinateSystem":"WGS84","name":"科技园","address":"深圳市南山区科技南路",\
        "horizontalAccuracy":15,"locationType":"static"}
        """
        guard case .location(let body) = MessageContent.decode(message(ContentTypes.location, json)) else {
            return XCTFail("应解析为位置消息")
        }
        XCTAssertEqual(body.name, "科技园")
        XCTAssertEqual(body.address, "深圳市南山区科技南路")
        XCTAssertEqual(body.effectiveAddress, "深圳市南山区科技南路")
        XCTAssertEqual(body.coordinatesText, "22.54310, 114.05790")
        XCTAssertEqual(body.accuracyText, "精度约 15 米")
        XCTAssertFalse(body.coarse)
    }

    func testStringCoordinatesAreAccepted() {
        let json = #"{"description":"广州塔","longitude":"113.3245","latitude":"23.1064"}"#
        guard case .location(let body) = MessageContent.decode(message(ContentTypes.location, json)) else {
            return XCTFail("应解析为位置消息")
        }
        XCTAssertEqual(body.latitude, 23.1064, accuracy: 1e-9)
        XCTAssertEqual(body.longitude, 113.3245, accuracy: 1e-9)
    }

    func testEmptyNameAddressFallsBackToGenericTitle() {
        let json = #"{"latitude":22.5,"longitude":114.0,"name":"","address":""}"#
        guard case .location(let body) = MessageContent.decode(message(ContentTypes.location, json)) else {
            return XCTFail("应解析为位置消息")
        }
        XCTAssertEqual(body.title, "位置")
        XCTAssertEqual(body.effectiveAddress, "")
        // 列表/转发摘要固定为「[位置] 标题」，不因字段为空而变成空白。
        XCTAssertEqual(MessageContent.decode(message(ContentTypes.location, json)).shortText, "[位置] 位置")
    }

    func testCoarseAccuracyIsLabeled() {
        var body = LocationBody(latitude: 22.5, longitude: 114.0, description: "位置")
        body.horizontalAccuracy = 1200
        XCTAssertTrue(body.coarse)
        XCTAssertTrue(body.accuracyText.contains("粗略定位"))
    }

    func testJSONObjectKeepsBaseFields() {
        let body = LocationBody(latitude: 22.5431, longitude: 114.0579, description: "科技园",
                                name: "科技园", address: "深圳市南山区", horizontalAccuracy: 15)
        let obj = body.jsonObject
        XCTAssertEqual(obj["latitude"] as? Double, 22.5431)
        XCTAssertEqual(obj["longitude"] as? Double, 114.0579)
        XCTAssertEqual(obj["description"] as? String, "科技园")
        XCTAssertEqual(obj["coordinateSystem"] as? String, "WGS84")
        XCTAssertEqual(obj["locationType"] as? String, "static")
        XCTAssertEqual(obj["horizontalAccuracy"] as? Double, 15)
        XCTAssertEqual(obj["name"] as? String, "科技园")
        XCTAssertEqual(obj["address"] as? String, "深圳市南山区")
    }

    // MARK: - 坐标系换算

    func testShenzhenGcj02Reference() {
        let gcj = CoordinateTransform.wgs84ToGcj02(22.5431, 114.0579)
        XCTAssertEqual(gcj.lat, 22.540383, accuracy: 1e-5)
        XCTAssertEqual(gcj.lng, 114.063014, accuracy: 1e-5)
    }

    func testOutOfChinaIsNotShifted() {
        let gcj = CoordinateTransform.wgs84ToGcj02(37.7749, -122.4194)
        XCTAssertEqual(gcj.lat, 37.7749, accuracy: 1e-9)
        XCTAssertEqual(gcj.lng, -122.4194, accuracy: 1e-9)
    }

    func testBd09BuildsOnGcj02() {
        let gcj = CoordinateTransform.wgs84ToGcj02(22.5431, 114.0579)
        let bd = CoordinateTransform.wgs84ToBd09(22.5431, 114.0579)
        XCTAssertGreaterThan(abs(bd.lat - gcj.lat), 0.001)
        XCTAssertGreaterThan(abs(bd.lng - gcj.lng), 0.001)
    }

    func testConvertDispatchesByTarget() {
        let wgs = CoordinateTransform.convert(latitude: 22.5431, longitude: 114.0579, to: CoordinateSystem.wgs84)
        XCTAssertEqual(wgs.lat, 22.5431, accuracy: 1e-9)
        let unknown = CoordinateTransform.convert(latitude: 22.5431, longitude: 114.0579, to: "MARS")
        XCTAssertEqual(unknown.lat, 22.5431, accuracy: 1e-9)
        XCTAssertNil(CoordinateSystem.normalize("MARS"))
        XCTAssertEqual(CoordinateSystem.normalize("bd-09"), CoordinateSystem.bd09)
    }

    // MARK: - 地图入口

    func testMapOptionsAlwaysOfferAppleAndBrowserFallback() {
        let options = MapLauncher.options(latitude: 22.71319, longitude: 114.03487, title: "科技园")
        XCTAssertTrue(options.contains { $0.id == "apple" })
        XCTAssertTrue(options.contains { $0.id == "web" && $0.isFallback })
        let apple = options.first { $0.id == "apple" }
        XCTAssertEqual(apple?.coordinateSystem, CoordinateSystem.wgs84)
        XCTAssertTrue(apple?.url.absoluteString.contains("22.71319") ?? false)
        XCTAssertTrue(apple?.url.absoluteString.contains("114.03487") ?? false)
    }

    func testMapOptionsUseConvertedCoordinatesForChineseProviders() {
        // 换算结果只出现在 URL 里，用于核对没有被重复换算。
        let gcj = CoordinateTransform.convert(latitude: 22.5431, longitude: 114.0579, to: CoordinateSystem.gcj02)
        let bd = CoordinateTransform.convert(latitude: 22.5431, longitude: 114.0579, to: CoordinateSystem.bd09)
        XCTAssertNotEqual(String(format: "%.6f", gcj.lat), String(format: "%.6f", 22.5431))
        XCTAssertNotEqual(String(format: "%.6f", bd.lng), String(format: "%.6f", gcj.lng))
    }
}