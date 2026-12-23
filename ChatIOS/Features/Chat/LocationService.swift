import Combine
import CoreLocation
import Foundation

/// 定位界面的状态机。每个失败分支都必须给出可操作的下一步，
/// 任何情况下都不退化成「手动输入经纬度」。
enum LocationUiState: Equatable {
    case idle
    case locating
    case ready(LocationFix)
    case permissionDenied
    case permissionDeniedForever
    case serviceDisabled
    case timeout
    case networkUnavailable
    case failed(String)
}

enum LocationError: Error {
    case timeout
}

/// 单次定位服务（Core Location）。
///
/// 只做前台单次定位：`requestLocation()` + 超时兜底，不申请 Always、不后台持续定位。
/// 逆地理编码（CLGeocoder）是尽力而为的补充，失败时位置消息照常可发送。
@MainActor
final class LocationService: NSObject, ObservableObject {
    @Published private(set) var state: LocationUiState = .idle

    /// 单次定位超时（秒）。超时后提示重试，不无限等 GPS。
    static let locateTimeout: TimeInterval = 15
    /// 逆地理编码超时（秒）。超过就放弃地址，只用坐标发送。
    static let geocodeTimeout: TimeInterval = 3.5
    /// 立即返回的高精度阈值（米）。
    static let goodAccuracy: Double = 35

    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    private var deadlineTask: Task<Void, Never>?
    private var geocodeToken: UUID?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = kCLDistanceFilterNone
    }

    var authorizationStatus: CLAuthorizationStatus { manager.authorizationStatus }

    // MARK: - 对外入口

    /// 重新定位。已授权时直接取一次位置；未决定时先请求 When In Use 权限。
    func locate() {
        guard state != .locating else { return }
        geocodeToken = nil
        geocoder.cancelGeocode()

        guard CLLocationManager.locationServicesEnabled() else {
            state = .serviceDisabled
            return
        }

        switch manager.authorizationStatus {
        case .notDetermined:
            // 系统弹窗只会出现一次；授权结果在 locationManagerDidChangeAuthorization 里继续。
            state = .locating
            manager.requestWhenInUseAuthorization()
        case .denied:
            // iOS 一旦 deny 就不会再弹窗，只能引导用户去系统设置。
            state = .permissionDeniedForever
        case .restricted:
            state = .permissionDenied
        case .authorizedWhenInUse, .authorizedAlways:
            startSingleFix()
        @unknown default:
            state = .failed("定位权限状态异常，请在系统设置中检查")
        }
    }

    /// 关闭/离开界面时停止一切定位请求，避免后台残留。
    func stop() {
        deadlineTask?.cancel()
        deadlineTask = nil
        geocodeToken = nil
        geocoder.cancelGeocode()
        manager.stopUpdatingLocation()
    }

    // MARK: - 内部实现

    private func startSingleFix() {
        state = .locating
        manager.requestLocation()
        deadlineTask?.cancel()
        deadlineTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.locateTimeout * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            guard case .locating = self.state else { return }
            self.manager.stopUpdatingLocation()
            self.state = .timeout
        }
    }

    private func apply(_ location: CLLocation) {
        deadlineTask?.cancel()
        deadlineTask = nil

        let accuracy = location.horizontalAccuracy
        // 精度 < 0 表示本次定位无效（例如刚打开 GPS），按低精度处理但不伪造数值。
        var fix = LocationFix(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            accuracyMeters: max(0, accuracy),
            timestamp: location.timestamp
        )
        fix.name = ""
        fix.address = ""
        state = .ready(fix)
        reverseGeocode(location)
    }

    private func applyPlacemark(name: String, address: String) {
        guard case .ready(var fix) = state else { return }
        if !name.isEmpty { fix.name = name }
        if !address.isEmpty { fix.address = address }
        state = .ready(fix)
    }

    /// 逆地理编码：拿到地点名/地址最好，拿不到也绝不影响发送。
    private func reverseGeocode(_ location: CLLocation) {
        geocoder.cancelGeocode()
        let token = UUID()
        geocodeToken = token

        geocoder.reverseGeocodeLocation(location) { [weak self] placemarks, _ in
            let placemark = placemarks?.first
            let name = placemark?.name ?? ""
            let address = Self.formatAddress(placemark)
            Task { @MainActor [weak self] in
                guard let self, self.geocodeToken == token else { return }
                self.geocodeToken = nil
                self.applyPlacemark(name: name, address: address)
            }
        }

        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.geocodeTimeout * 1_000_000_000))
            guard let self, self.geocodeToken == token else { return }
            self.geocodeToken = nil
            self.geocoder.cancelGeocode()
        }
    }

    private static func formatAddress(_ placemark: CLPlacemark?) -> String {
        guard let placemark else { return "" }
        let parts = [
            placemark.administrativeArea,
            placemark.locality,
            placemark.subLocality,
            placemark.thoroughfare,
            placemark.subThoroughfare,
        ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        var unique: [String] = []
        for part in parts where !unique.contains(part) {
            unique.append(part)
        }
        return unique.joined(separator: "")
    }
}

extension LocationService: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard case .locating = self.state else { return }
            switch status {
            case .authorizedWhenInUse, .authorizedAlways:
                self.startSingleFix()
            case .denied:
                self.state = .permissionDeniedForever
            case .restricted:
                self.state = .permissionDenied
            case .notDetermined:
                break
            @unknown default:
                self.state = .failed("定位权限状态异常，请在系统设置中检查")
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor [weak self] in
            guard let self, case .locating = self.state else { return }
            self.apply(location)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let code = (error as? CLError)?.code
        Task { @MainActor [weak self] in
            guard let self, case .locating = self.state else { return }
            self.deadlineTask?.cancel()
            self.deadlineTask = nil
            switch code {
            case .denied:
                self.state = .permissionDeniedForever
            case .network:
                self.state = .networkUnavailable
            case .locationUnknown:
                self.state = .failed("暂时无法确定位置，请到信号更好的地方重试")
            default:
                self.state = .failed("定位失败，请重试")
            }
        }
    }
}