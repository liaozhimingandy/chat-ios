import Foundation

/// 坐标系标识。消息里始终保存设备定位 API 直接给出的 WGS84 原始坐标，
/// 只在把坐标交给地图 App 的瞬间临时换算，不回写消息、不重复换算。
enum CoordinateSystem {
    static let wgs84 = "WGS84"
    static let gcj02 = "GCJ02"
    static let bd09 = "BD09"

    /// 规范化坐标系标签：空值按 WGS84 处理（Android/iOS 定位都是 WGS84），
    /// 兼容连字符与大小写写法；无法识别时返回 nil，由调用方决定是否报错。
    static func normalize(_ raw: String) -> String? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "", "WGS84", "WGS-84": return wgs84
        case "GCJ02", "GCJ-02": return gcj02
        case "BD09", "BD-09", "BD09LL": return bd09
        default: return nil
        }
    }
}

/// 位置消息正文，与 AIM `ContentType = 109 (Location)` 的 locationElem 一一对应。
///
/// 基础三字段 `latitude` / `longitude` / `description` 保持历史语义不变；
/// `name` / `address` / `coordinateSystem` / `horizontalAccuracy` / `locationType`
/// 为向后兼容的可选扩展字段，旧客户端忽略它们，旧消息解析后取默认值。
struct LocationBody: Equatable {
    var latitude: Double
    var longitude: Double
    var description: String
    var name: String = ""
    var address: String = ""
    var coordinateSystem: String = CoordinateSystem.wgs84
    /// 水平精度（米）。0 表示未知。
    var horizontalAccuracy: Double = 0
    /// static = 固定位置；live = 实时共享（当前只发送 static）。
    var locationType: String = "static"

    /// 优先展示地点名，其次描述，最后兜底「位置」，保证任何字段为空都能渲染。
    var title: String {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty { return trimmedName }
        let trimmedDesc = description.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedDesc.isEmpty && trimmedDesc != "位置" { return trimmedDesc }
        return "位置"
    }

    /// 地址描述：优先结构化 address，缺失时退回 description（旧消息只有该字段）。
    var effectiveAddress: String {
        let addr = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !addr.isEmpty { return addr }
        let desc = description.trimmingCharacters(in: .whitespacesAndNewlines)
        if !desc.isEmpty && desc != title { return desc }
        return ""
    }

    var coordinatesText: String { String(format: "%.5f, %.5f", latitude, longitude) }

    /// 只有明确超过 100 米才算粗略定位，避免把 30 米级定位说成「粗略」。
    var coarse: Bool { horizontalAccuracy <= 0 || horizontalAccuracy > 100 }

    var accuracyText: String {
        guard horizontalAccuracy > 0 else { return "精度未知" }
        if horizontalAccuracy < 1 { return "精度约 1 米内" }
        let meters = Int(horizontalAccuracy.rounded())
        if meters > 100 { return "粗略定位，约 \(meters) 米" }
        return "精度约 \(meters) 米"
    }

    /// 坐标是否可用：纬度 ±90、经度 ±180，且不能是 (0,0)。
    var hasValidCoordinate: Bool {
        guard abs(latitude) <= 90, abs(longitude) <= 180 else { return false }
        return !(abs(latitude) < 0.000001 && abs(longitude) < 0.000001)
    }

    /// 解析 locationElem JSON。兼容数字/字符串坐标与历史仅三字段的消息。
    static func decode(_ obj: [String: Any]?) -> LocationBody {
        let raw = obj ?? [:]
        let description = (raw["description"] as? String) ?? ""
        let name = (raw["name"] as? String) ?? ""
        let address = (raw["address"] as? String) ?? ""
        let coordinateSystem = CoordinateSystem.normalize((raw["coordinateSystem"] as? String) ?? "")
            ?? CoordinateSystem.wgs84
        let locationTypeRaw = (raw["locationType"] as? String) ?? ""
        let locationType = (locationTypeRaw == "live" || locationTypeRaw == "static") ? locationTypeRaw : "static"
        var body = LocationBody(
            latitude: number(raw["latitude"]) ?? 0,
            longitude: number(raw["longitude"]) ?? 0,
            description: description,
            name: name,
            address: address,
            coordinateSystem: coordinateSystem,
            horizontalAccuracy: max(0, number(raw["horizontalAccuracy"]) ?? 0),
            locationType: locationType
        )
        // 旧消息可能只写了坐标，description 为空时用地点名兜底，避免气泡标题空白。
        if body.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body.description = name
        }
        return body
    }

    /// 发送/预览用的 JSON 负载，字段顺序与协议一致，空值不写。
    var jsonObject: [String: Any] {
        var obj: [String: Any] = [
            "description": title,
            "longitude": longitude,
            "latitude": latitude,
            "coordinateSystem": coordinateSystem,
            "locationType": locationType,
        ]
        if !name.isEmpty { obj["name"] = name }
        if !address.isEmpty { obj["address"] = address }
        if horizontalAccuracy > 0 { obj["horizontalAccuracy"] = horizontalAccuracy }
        return obj
    }

    private static func number(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }
}

/// 一次定位结果。坐标固定是 WGS84 原始值，不做任何采集阶段的坐标系换算。
struct LocationFix: Equatable {
    var latitude: Double
    var longitude: Double
    /// 水平精度（米）；<= 0 表示系统没有给出精度。
    var accuracyMeters: Double
    var name: String = ""
    var address: String = ""
    var timestamp: Date = Date()

    var displayDescription: String {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedName.isEmpty { return trimmedName }
        let trimmedAddress = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedAddress.isEmpty { return trimmedAddress }
        return "当前位置"
    }

    var coarse: Bool { accuracyMeters <= 0 || accuracyMeters > 100 }

    var coordinatesText: String { String(format: "%.5f, %.5f", latitude, longitude) }

    var accuracyText: String {
        guard accuracyMeters > 0 else { return "精度未知" }
        if accuracyMeters < 1 { return "精度约 1 米内" }
        let meters = Int(accuracyMeters.rounded())
        if meters > 100 { return "粗略定位，约 \(meters) 米" }
        return "精度约 \(meters) 米"
    }

    var locationBody: LocationBody {
        LocationBody(
            latitude: latitude,
            longitude: longitude,
            description: displayDescription,
            name: name,
            address: address,
            coordinateSystem: CoordinateSystem.wgs84,
            horizontalAccuracy: accuracyMeters,
            locationType: "static"
        )
    }
}