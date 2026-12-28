import AVFoundation
import Foundation

/// 主叫等待接听时是否应该播放回铃音（对齐 Android `CallRepository.syncRingback` 的判定）。
enum CallRingbackPolicy {
    static func shouldPlay(
        outgoing: Bool,
        phaseIsOutgoing: Bool,
        connected: Bool,
        callID: String,
        notificationsEnabled: Bool,
        ringtoneEnabled: Bool,
        outputVolume: Float
    ) -> Bool {
        guard outgoing, phaseIsOutgoing, !connected, !callID.isEmpty else { return false }
        guard notificationsEnabled, ringtoneEnabled else { return false }
        // 对齐 Android：系统静音/音量为 0 时不响；iOS 静音开关由 soloAmbient 音频会话自动抑制。
        return outputVolume > 0.001
    }
}

/// 主叫回铃音播放器：循环播放 `live.wav`，直到接听/挂断/超时或关闭铃声设置。
@MainActor
final class CallRingbackPlayer {
    private var player: AVAudioPlayer?
    private var activeCallID: String?

    /// 开始播放指定通话的回铃音；同一通话重复调用不会重启。
    func start(callID: String) {
        guard !callID.isEmpty else { return }
        if activeCallID == callID, let player, player.isPlaying { return }

        stopInternal()
        guard let url = Bundle.main.url(forResource: "live", withExtension: "wav") else {
            NSLog("[AIM] ringback asset live.wav missing")
            return
        }

        let audioSession = AVAudioSession.sharedInstance()
        do {
            // soloAmbient 遵循系统静音开关：手机静音/振动时回铃音自动不响。
            try audioSession.setCategory(.soloAmbient, mode: .default, options: [])
            try audioSession.setActive(true)
        } catch {
            NSLog("[AIM] ringback audio session error: %@", error.localizedDescription)
            return
        }

        do {
            let next = try AVAudioPlayer(contentsOf: url)
            next.numberOfLoops = -1
            next.volume = 1
            next.prepareToPlay()
            let started = next.play()
            player = next
            activeCallID = callID
            NSLog("[AIM] ringback started call=%@ playing=%@", callID, started ? "true" : "false")
        } catch {
            NSLog("[AIM] ringback start failed call=%@: %@", callID, error.localizedDescription)
            try? audioSession.setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }

    /// 停止回铃音；传入 callID 时，旧通话的迟到回调不会停掉新通话的回铃音。
    func stop(callID: String? = nil) {
        if let callID, let activeCallID, activeCallID != callID { return }
        stopInternal()
    }

    private func stopInternal() {
        guard player != nil || activeCallID != nil else { return }
        player?.stop()
        player = nil
        activeCallID = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }
}