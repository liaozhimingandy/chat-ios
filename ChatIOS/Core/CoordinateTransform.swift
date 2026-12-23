import Foundation

/// 坐标系适配层：WGS84（iOS Core Location 原始值）→ GCJ-02（高德/腾讯）→ BD-09（百度）。
///
/// 只在把坐标交给地图 App 的瞬间换算一次；消息里永远保存 WGS84 原始值，
/// 换算结果不回写消息、也不会对同一坐标做二次换算。
enum CoordinateTransform {
    private static let a = 6_378_245.0
    private static let ee = 0.006_693_421_622_965_943
    private static let xPi = Double.pi * 3000.0 / 180.0

    /// 境外坐标不做偏移（GCJ-02 只在中国大陆范围内生效）。
    static func outOfChina(latitude: Double, longitude: Double) -> Bool {
        longitude < 72.004 || longitude > 137.8347 || latitude < 0.8293 || latitude > 55.8271
    }

    static func wgs84ToGcj02(_ latitude: Double, _ longitude: Double) -> (lat: Double, lng: Double) {
        if outOfChina(latitude: latitude, longitude: longitude) { return (latitude, longitude) }
        var dLat = transformLat(x: longitude - 105.0, y: latitude - 35.0)
        var dLng = transformLng(x: longitude - 105.0, y: latitude - 35.0)
        let radLat = latitude / 180.0 * Double.pi
        var magic = sin(radLat)
        magic = 1 - ee * magic * magic
        let sqrtMagic = sqrt(magic)
        dLat = (dLat * 180.0) / ((a * (1 - ee)) / (magic * sqrtMagic) * Double.pi)
        dLng = (dLng * 180.0) / (a / sqrtMagic * cos(radLat) * Double.pi)
        return (latitude + dLat, longitude + dLng)
    }

    static func gcj02ToBd09(_ latitude: Double, _ longitude: Double) -> (lat: Double, lng: Double) {
        let z = sqrt(longitude * longitude + latitude * latitude) + 0.00002 * sin(latitude * xPi)
        let theta = atan2(latitude, longitude) + 0.000003 * cos(longitude * xPi)
        return (z * sin(theta) + 0.006, z * cos(theta) + 0.0065)
    }

    static func wgs84ToBd09(_ latitude: Double, _ longitude: Double) -> (lat: Double, lng: Double) {
        let gcj = wgs84ToGcj02(latitude, longitude)
        return gcj02ToBd09(gcj.lat, gcj.lng)
    }

    /// 按目标坐标系取坐标；未知目标按 WGS84 原值返回，绝不猜一个偏移。
    static func convert(latitude: Double, longitude: Double, to coordinateSystem: String) -> (lat: Double, lng: Double) {
        switch CoordinateSystem.normalize(coordinateSystem) {
        case CoordinateSystem.gcj02: return wgs84ToGcj02(latitude, longitude)
        case CoordinateSystem.bd09: return wgs84ToBd09(latitude, longitude)
        default: return (latitude, longitude)
        }
    }

    private static func transformLat(x: Double, y: Double) -> Double {
        var ret = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * Double.pi) + 20.0 * sin(2.0 * x * Double.pi)) * 2.0 / 3.0
        ret += (20.0 * sin(y * Double.pi) + 40.0 * sin(y / 3.0 * Double.pi)) * 2.0 / 3.0
        ret += (160.0 * sin(y / 12.0 * Double.pi) + 320 * sin(y * Double.pi / 30.0)) * 2.0 / 3.0
        return ret
    }

    private static func transformLng(x: Double, y: Double) -> Double {
        var ret = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(abs(x))
        ret += (20.0 * sin(6.0 * x * Double.pi) + 20.0 * sin(2.0 * x * Double.pi)) * 2.0 / 3.0
        ret += (20.0 * sin(x * Double.pi) + 40.0 * sin(x / 3.0 * Double.pi)) * 2.0 / 3.0
        ret += (150.0 * sin(x / 12.0 * Double.pi) + 300.0 * sin(x / 30.0 * Double.pi)) * 2.0 / 3.0
        return ret
    }
}