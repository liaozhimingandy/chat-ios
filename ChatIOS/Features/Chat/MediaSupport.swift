import AVFoundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 本地媒体落盘（临时目录），发送由 SDK 上传，不在客户端拼远端 URL。
enum MediaStore {
    static func writeImage(_ image: UIImage, compression: CGFloat = 0.82) throws -> URL {
        guard let data = image.jpegData(compressionQuality: compression) else {
            throw AimError.state("图片编码失败")
        }
        let url = AppPaths.tempMediaDir.appendingPathComponent("img-\(UUID().uuidString).jpg")
        try data.write(to: url, options: [.atomic])
        return url
    }

    static func writeData(_ data: Data, ext: String) throws -> URL {
        let url = AppPaths.tempMediaDir.appendingPathComponent("media-\(UUID().uuidString).\(ext)")
        try data.write(to: url, options: [.atomic])
        return url
    }

    static func copyIncoming(_ source: URL) throws -> URL {
        let accessed = source.startAccessingSecurityScopedResource()
        defer { if accessed { source.stopAccessingSecurityScopedResource() } }
        let ext = source.pathExtension.isEmpty ? "dat" : source.pathExtension
        let dest = AppPaths.tempMediaDir.appendingPathComponent("file-\(UUID().uuidString).\(ext)")
        if FileManager.default.fileExists(atPath: dest.path) {
            try FileManager.default.removeItem(at: dest)
        }
        try FileManager.default.copyItem(at: source, to: dest)
        return dest
    }

    static func fileSize(_ url: URL) -> Int64 {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber else { return 0 }
        return size.int64Value
    }

    static func mimeType(for url: URL) -> String {
        if let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType { return type }
        return "application/octet-stream"
    }
}

/// 语音录制（AVFoundation）。录音期间由调用方控制 UI 状态。
@MainActor
final class VoiceRecorder: NSObject, ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var seconds: Int64 = 0
    @Published private(set) var permissionDenied = false

    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var url: URL?
    private var startedAt: Date?

    func requestPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    func start() async -> Bool {
        guard !isRecording else { return true }
        let granted = await requestPermission()
        guard granted else {
            permissionDenied = true
            return false
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)
            let url = AppPaths.tempMediaDir.appendingPathComponent("voice-\(UUID().uuidString).m4a")
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 22_050,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
            ]
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            guard recorder.record() else { return false }
            self.recorder = recorder
            self.url = url
            startedAt = Date()
            seconds = 0
            isRecording = true
            timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let startedAt = self.startedAt else { return }
                    self.seconds = Int64(Date().timeIntervalSince(startedAt))
                }
            }
            return true
        } catch {
            isRecording = false
            return false
        }
    }

    /// 结束录音并返回 (文件, 时长秒)。时长过短（<1s）时返回 nil 表示取消。
    func stop() -> (url: URL, seconds: Int64)? {
        guard isRecording else { return nil }
        timer?.invalidate()
        timer = nil
        recorder?.stop()
        recorder = nil
        isRecording = false
        let duration = max(1, seconds)
        defer {
            url = nil
            startedAt = nil
            seconds = 0
        }
        guard let audioURL = url else { return nil }
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        return (audioURL, duration)
    }

    func cancel() {
        timer?.invalidate()
        timer = nil
        recorder?.stop()
        recorder = nil
        if let url { try? FileManager.default.removeItem(at: url) }
        url = nil
        isRecording = false
        seconds = 0
        startedAt = nil
    }
}

/// 语音播放：同一时间只播放一条。
@MainActor
final class VoicePlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var playingID: String?
    private var player: AVAudioPlayer?

    func toggle(messageID: String, url: URL, earpiece: Bool = false) {
        if playingID == messageID {
            stop()
            return
        }
        stop()
        do {
            let session = AVAudioSession.sharedInstance()
            let canRecord = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            if earpiece && canRecord {
                // 听筒模式：走 playAndRecord + voiceChat，并强制不外放
                try session.setCategory(.playAndRecord, mode: .voiceChat, options: [])
                try session.overrideOutputAudioPort(.none)
            } else {
                try session.setCategory(.playback, mode: .default)
                try session.overrideOutputAudioPort(.speaker)
            }
            try session.setActive(true)
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = self
            player.prepareToPlay()
            player.play()
            self.player = player
            playingID = messageID
        } catch {
            playingID = nil
        }
    }

    func stop() {
        player?.stop()
        player = nil
        playingID = nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.playingID = nil
            self.player = nil
        }
    }
}

/// 系统相机（拍照）。
struct CameraPicker: UIViewControllerRepresentable {
    var onImage: (UIImage) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onImage: onImage) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let onImage: (UIImage) -> Void

        init(onImage: @escaping (UIImage) -> Void) {
            self.onImage = onImage
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage {
                onImage(image)
            }
            picker.dismiss(animated: true)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            picker.dismiss(animated: true)
        }
    }
}

/// 文档选择（文件消息）。
struct DocumentPicker: UIViewControllerRepresentable {
    var onPick: (URL) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: (URL) -> Void

        init(onPick: @escaping (URL) -> Void) {
            self.onPick = onPick
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard let url = urls.first else { return }
            onPick(url)
        }
    }
}
