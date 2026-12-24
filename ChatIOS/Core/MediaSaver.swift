import Foundation
import Photos
import UIKit

/// 聊天消息「保存图片/保存视频」落系统相册。
/// 网络下载复用 AimImageStore 的信任会话（内网自签域名也能下载），
/// 相册权限走 `PHPhotoLibrary` 的 addOnly 授权，被拒绝时明确返回 .denied 供界面提示。
enum MediaSaver {
    enum SaveResult {
        case success
        case denied
        case failed(String)
    }

    static func saveImage(_ url: URL) async -> SaveResult {
        guard let image = await AimImageStore.shared.image(for: url) else {
            return .failed("图片下载失败")
        }
        guard await authorized() else { return .denied }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }
            return .success
        } catch {
            return .failed("保存失败：\(error.localizedDescription)")
        }
    }

    static func saveVideo(_ url: URL) async -> SaveResult {
        guard let data = await AimImageStore.shared.data(for: url), !data.isEmpty else {
            return .failed("视频下载失败")
        }
        guard await authorized() else { return .denied }
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("aim_save_\(UUID().uuidString).mp4")
        do {
            try data.write(to: tmp, options: .atomic)
        } catch {
            return .failed("视频写入失败")
        }
        defer { try? FileManager.default.removeItem(at: tmp) }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: tmp)
            }
            return .success
        } catch {
            return .failed("保存失败：\(error.localizedDescription)")
        }
    }

    private static func authorized() async -> Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        switch status {
        case .authorized, .limited:
            return true
        case .notDetermined:
            let granted = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                PHPhotoLibrary.requestAuthorization(for: .addOnly) { new in
                    cont.resume(returning: new == .authorized || new == .limited)
                }
            }
            return granted
        default:
            return false
        }
    }

    static func message(for result: SaveResult, kind: String) -> String? {
        switch result {
        case .success:
            return "已保存\(kind)到相册"
        case .denied:
            return "没有相册写入权限，请到系统设置里开启"
        case .failed(let reason):
            return reason
        }
    }
}