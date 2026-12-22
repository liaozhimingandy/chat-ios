import Foundation
import UIKit

/// 稳定设备身份。
///
/// 设备 ID 必须在首次安装后生成一次并长期复用：应用重启、网络重连、Token 刷新都不能改变它。
/// 服务端 `devices.device_id` 依赖这个值做设备管理/远程下线，随机生成会让设备列表不断膨胀。
struct DeviceIdentity: Sendable {
    let deviceID: String

    static func load() -> DeviceIdentity {
        if let data = Keychain.get(account: Keychain.Item.deviceIdentity),
           let stored = String(data: data, encoding: .utf8),
           isAllowed(stored) {
            return DeviceIdentity(deviceID: stored)
        }
        let generated = "ios-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        if let data = generated.data(using: .utf8) {
            Keychain.set(data, account: Keychain.Item.deviceIdentity)
        }
        return DeviceIdentity(deviceID: generated)
    }

    /// 服务端要求：8~128 位，只含字母数字与 `-` `_` `.`。
    static func isAllowed(_ value: String) -> Bool {
        guard value.count >= 8, value.count <= 128 else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.")
        return value.unicodeScalars.allSatisfy { allowed.contains($0) }
    }
}

/// 设备型号/系统版本需要 UIKit，统一在主线程读取一次。
@MainActor
final class DeviceInfoProvider {
    static let shared = DeviceInfoProvider()

    let deviceName: String
    let osVersion: String

    private init() {
        let rawName = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        deviceName = rawName.isEmpty ? "iPhone" : rawName
        osVersion = "iOS \(UIDevice.current.systemVersion)"
    }

    /// 作为 `/auth/logto/exchange`、`/auth/qr/*` 的请求体。
    func describe(identity: DeviceIdentity, appVersion: String) -> [String: String] {
        [
            "device_id": identity.deviceID,
            "device_type": AppConfig.deviceType,
            "device_name": deviceName,
            "platform": AppConfig.platform,
            "os_version": osVersion,
            "app_version": appVersion,
        ]
    }
}
