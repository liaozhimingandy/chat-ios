import UIKit

/// 一个可用的地图入口。`coordinateSystem` 只用于如实标注给用户看，
/// 换算在生成 URL 时一次性完成，不回写消息里的 WGS84 原始坐标。
struct MapOption: Identifiable, Equatable {
    let id: String
    let label: String
    let url: URL
    let coordinateSystem: String
    let isFallback: Bool
    /// 第三方 App scheme 打不开时的网页兜底；Apple 地图/网页入口为 nil。
    var webFallback: URL? = nil

    var subtitle: String {
        isFallback ? "浏览器打开 · \(coordinateSystem)" : "坐标系 \(coordinateSystem)"
    }
}

/// 系统地图跳转适配层：AIM 不做导航，只把坐标交给用户手机上的地图 App。
///
/// 覆盖率优先：Apple 地图（任何设备都能用）→ Google/百度/高德/腾讯（仅已安装时出现）
/// → 浏览器地图。某一家缺失或跳转失败都不影响其他入口，也不强制安装任何地图。
enum MapLauncher {
    private static let referer = "aim.app"
    private static let appName = "AIM"

    /// 生成候选入口（已按设备实际能力过滤）。
    static func options(latitude: Double, longitude: Double, title: String, address: String = "") -> [MapOption] {
        let label = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "位置" : title
        let wgs = CoordinateTransform.convert(latitude: latitude, longitude: longitude, to: CoordinateSystem.wgs84)
        let gcj = CoordinateTransform.convert(latitude: latitude, longitude: longitude, to: CoordinateSystem.gcj02)
        let bd = CoordinateTransform.convert(latitude: latitude, longitude: longitude, to: CoordinateSystem.bd09)

        var result: [MapOption] = []

        // 1) Apple 地图：https 通用链接任何设备都能处理，作为系统默认地图始终保留。
        if let url = URL(string: "https://maps.apple.com/?ll=\(wgs.lat),\(wgs.lng)&q=\(encode(label))&z=17") {
            result.append(MapOption(id: "apple", label: "Apple 地图", url: url,
                                    coordinateSystem: CoordinateSystem.wgs84, isFallback: false))
        }

        // 2) Google 地图：装了 App 走官方 scheme，否则走官方 Maps URLs（由系统/浏览器接管）。
        let googleWeb = URL(string: "https://www.google.com/maps/search/?api=1&query=\(wgs.lat),\(wgs.lng)")
        if let appURL = URL(string: "comgooglemaps://?q=\(wgs.lat),\(wgs.lng)&center=\(wgs.lat),\(wgs.lng)&zoom=17"),
           canOpen(appURL) {
            result.append(MapOption(id: "google", label: "Google 地图", url: appURL,
                                    coordinateSystem: CoordinateSystem.wgs84, isFallback: false,
                                    webFallback: googleWeb))
        } else if let googleWeb {
            result.append(MapOption(id: "google", label: "Google 地图", url: googleWeb,
                                    coordinateSystem: CoordinateSystem.wgs84, isFallback: false))
        }

        // 3) 百度地图：BD-09。
        if let url = URL(string: "baidumap://map/marker?location=\(bd.lat),\(bd.lng)"
                         + "&title=\(encode(label))&content=\(encode(address))"
                         + "&coord_type=bd09ll&src=\(referer)"),
           canOpen(url) {
            result.append(MapOption(id: "baidu", label: "百度地图", url: url,
                                    coordinateSystem: CoordinateSystem.bd09, isFallback: false,
                                    webFallback: googleWeb))
        }

        // 4) 高德地图：GCJ-02。
        if let url = URL(string: "iosamap://viewMap?sourceApplication=\(appName)"
                         + "&poiname=\(encode(label))&lat=\(gcj.lat)&lon=\(gcj.lng)&dev=0"),
           canOpen(url) {
            result.append(MapOption(id: "amap", label: "高德地图", url: url,
                                    coordinateSystem: CoordinateSystem.gcj02, isFallback: false,
                                    webFallback: googleWeb))
        }

        // 5) 腾讯地图：GCJ-02。
        if let url = URL(string: "qqmap://map/marker?marker=coord:\(gcj.lat),\(gcj.lng)"
                         + ";title:\(encode(label));addr:\(encode(address))&referer=\(referer)"),
           canOpen(url) {
            result.append(MapOption(id: "tencent", label: "腾讯地图", url: url,
                                    coordinateSystem: CoordinateSystem.gcj02, isFallback: false,
                                    webFallback: googleWeb))
        }

        // 6) 浏览器兜底：不依赖任何第三方 App，也不自建瓦片服务。
        if let web = URL(string: "https://www.openstreetmap.org/?mlat=\(wgs.lat)&mlon=\(wgs.lng)#map=17/\(wgs.lat)/\(wgs.lng)") {
            result.append(MapOption(id: "web", label: "浏览器地图", url: web,
                                    coordinateSystem: CoordinateSystem.wgs84, isFallback: true))
        }
        return result
    }

    static func open(_ option: MapOption) {
        let application = UIApplication.shared
        application.open(option.url, options: [:]) { success in
            // 某个 App 的 scheme 打不开（例如已卸载或未列入白名单）时退回网页，保证一定有出口。
            guard !success, let web = option.webFallback else { return }
            application.open(web, options: [:], completionHandler: nil)
        }
    }

    @discardableResult
    static func copyCoordinates(latitude: Double, longitude: Double) -> Bool {
        UIPasteboard.general.string = String(format: "%.6f,%.6f", latitude, longitude)
        return true
    }

    // MARK: - 辅助

    private static func encode(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
    }

    private static func canOpen(_ url: URL) -> Bool {
        UIApplication.shared.canOpenURL(url)
    }
}