import AVFoundation
import CallKit
import Combine
import Foundation
import PushKit
import UIKit

/// 当前通话（单聊或群聊）。
struct CallSession: Equatable {
    var callID: String
    var roomName: String = ""
    var peerID: String = ""
    var peerName: String = ""
    var groupID: String = ""
    var groupName: String = ""
    var video: Bool = false
    var outgoing: Bool = true
    var connectedAtMs: Int64 = 0
    var startedAtMs: Int64 = 0
    var endedAtMs: Int64 = 0
    var stateName: String = ""
    var endReason: String = ""
    var participants: [CallParticipantInfo] = []

    var isGroup: Bool { !groupID.isEmpty }
    var displayName: String { isGroup ? (groupName.isEmpty ? "群通话" : groupName) : (peerName.isEmpty ? peerID : peerName) }

    /// 只有真正接通后才开始计时。
    var isConnected: Bool { connectedAtMs > 0 }

    func elapsedSeconds(now: Date = Date()) -> Int64 {
        guard connectedAtMs > 0 else { return 0 }
        let end = endedAtMs > 0 ? endedAtMs : Int64(now.timeIntervalSince1970 * 1000)
        return max(0, (end - connectedAtMs) / 1000)
    }
}

struct CallParticipantInfo: Identifiable, Equatable {
    var userID: String
    var deviceID: String = ""
    var isLocal: Bool = false
    var stateName: String = ""

    var id: String { "\(userID)-\(deviceID)" }
    var displayName: String { userID.isEmpty ? deviceID : userID }
}

/// 通话状态机 + CallKit + PushKit + LiveKit 媒体控制。
///
/// 责任边界：
/// - 业务信令（发起/接听/拒绝/挂断/房间与 Token）全部走 AIM Server 的 rtc.* 接口；
/// - LiveKit 只负责媒体传输，由 SDK 的 `AIMMediaEngine` 持有；
/// - CallKit 负责系统来电界面、音频会话与锁屏交互；
/// - PushKit 只在拿到 VoIP 证书并通过 APNs 下发时才生效（见 README「已知限制」）。
@MainActor
final class CallManager: NSObject, ObservableObject {
    enum Phase: Equatable {
        case idle
        case outgoing
        case incoming
        case connected
        case ended
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var session: CallSession?
    @Published private(set) var micOn = true
    @Published private(set) var cameraOn = true
    @Published private(set) var speakerOn = true
    @Published private(set) var mediaState: String = ""
    @Published private(set) var errorText: String?
    /// 非错误的操作反馈（例如“已邀请 2 位成员”）。
    @Published private(set) var noticeText: String?

    private let backend: AIMBackend

    /// LiveKit 房间对象（由 SDK 的 AIMMediaEngine 持有），未链接 SDK 时为 nil。
    var mediaRoom: AnyObject? { backend.mediaRoom }
    private let auth: AuthRepository
    private let settings: AppSettings
    private let history: CallHistoryStore
    private let callKit = CallKitController()
    private let pushKit = PushKitController()
    private let ringbackPlayer = CallRingbackPlayer()
    private var cancellables = Set<AnyCancellable>()

    private var pollTask: Task<Void, Never>?
    private var tickTask: Task<Void, Never>?

    init(backend: AIMBackend, auth: AuthRepository, settings: AppSettings, history: CallHistoryStore) {
        self.backend = backend
        self.auth = auth
        self.settings = settings
        self.history = history
        super.init()

        callKit.onAnswer = { [weak self] in
            Task { await self?.answer() }
        }
        callKit.onEnd = { [weak self] in
            Task { await self?.hangUp() }
        }
        callKit.onMuteToggle = { [weak self] muted in
            Task { await self?.setMic(!muted) }
        }
        pushKit.onVoIPToken = { token in
            // VoIP Token 必须上报给 AIM Server 才能收到后台来电，当前服务端未提供注册接口。
            NSLog("[AIM] VoIP token received (upload API not available): %@", token)
        }
        pushKit.onIncomingPush = { [weak self] payload in
            Task { await self?.handleVoIPPush(payload) }
        }

        // 与 Android 一致：通知/来电铃声开关变化时立即同步主叫回铃音。
        settings.$notificationsEnabled
            .combineLatest(settings.$incomingCallRingtone)
            .sink { [weak self] _, _ in
                Task { @MainActor in self?.syncRingback() }
            }
            .store(in: &cancellables)
    }

    var isBusy: Bool { phase != .idle }

    // MARK: - 生命周期兜底

    func checkActiveCallOnLaunch() async {
        guard auth.phase == .signedIn else { return }
        do {
            if let group = try await backend.activeGroupCall() {
                applyGroupSnapshot(group)
                beginPolling()
                return
            }
            if let call = try await backend.activeCall() {
                applySnapshot(call)
                if call.terminal { finish(reason: call.endReason) } else { beginPolling() }
            }
        } catch {
            // 没有通话时接口返回空，这里不打扰用户。
        }
    }

    func reset() {
        pollTask?.cancel()
        tickTask?.cancel()
        ringbackPlayer.stop()
        phase = .idle
        session = nil
        mediaState = ""
        errorText = nil
        noticeText = nil
    }

    // MARK: - 单聊通话

    func start(peerID: String, peerName: String, video: Bool) async {
        guard auth.phase == .signedIn else {
            errorText = "请先登录"
            return
        }
        guard !peerID.isEmpty else { return }
        errorText = nil
        ringbackPlayer.stop()
        phase = .outgoing
        session = CallSession(callID: "", peerID: peerID, peerName: peerName, video: video,
                              outgoing: true, startedAtMs: Self.nowMs())
        cameraOn = video
        do {
            let snapshot = try await backend.startCall(calleeID: peerID, video: video)
            applySnapshot(snapshot, peerName: peerName)
            callKit.reportOutgoing(callID: snapshot.callID, handle: peerName.isEmpty ? peerID : peerName, video: video)
            beginPolling()
            syncRingback()
        } catch {
            fail(error.asAimError)
        }
    }

    func answer() async {
        guard let current = session, phase == .incoming || phase == .outgoing else { return }
        do {
            if current.isGroup {
                let group = try await backend.acceptGroupCall(callID: current.callID)
                applyGroupSnapshot(group)
            } else {
                let call = try await backend.acceptCall(callID: current.callID)
                applySnapshot(call)
            }
            callKit.markAnswered(callID: current.callID)
            syncRingback()
            activateAudioSession(video: current.video)
            phase = .connected
            beginPolling()
        } catch {
            fail(error.asAimError)
        }
    }

    func reject() async {
        guard let current = session else { return }
        ringbackPlayer.stop()
        do {
            if current.isGroup {
                _ = try await backend.leaveGroupCall(callID: current.callID, reason: "rejected")
            } else {
                _ = try await backend.rejectCall(callID: current.callID, reason: "declined")
            }
        } catch {
            // 拒绝失败也要收起界面，避免卡在来电状态。
        }
        callKit.reportEnded(callID: current.callID)
        recordHistory(for: current, status: "rejected")
        reset()
    }

    func hangUp() async {
        guard let current = session else {
            reset()
            return
        }
        ringbackPlayer.stop()
        do {
            if current.isGroup {
                _ = phase == .connected
                    ? try await backend.leaveGroupCall(callID: current.callID, reason: "hangup")
                    : try await backend.leaveGroupCall(callID: current.callID, reason: "cancel")
            } else if phase == .connected {
                _ = try await backend.endCall(callID: current.callID, reason: "hangup")
            } else if current.outgoing {
                _ = try await backend.cancelCall(callID: current.callID)
            } else {
                _ = try await backend.rejectCall(callID: current.callID, reason: "declined")
            }
        } catch {
            // 网络异常时服务端会按超时收尾，这里只做本地收尾。
        }
        callKit.reportEnded(callID: current.callID)
        let status = phase == .connected ? "completed" : (current.outgoing ? "cancelled" : "rejected")
        recordHistory(for: current, status: status)
        reset()
    }

    // MARK: - 群通话

    func startGroup(groupID: String, groupName: String, video: Bool, invite: [String] = []) async {
        guard auth.phase == .signedIn else {
            errorText = "请先登录"
            return
        }
        errorText = nil
        ringbackPlayer.stop()
        phase = .outgoing
        session = CallSession(callID: "", groupID: groupID, groupName: groupName, video: video,
                              outgoing: true, startedAtMs: Self.nowMs())
        cameraOn = video
        do {
            let snapshot = try await backend.startGroupCall(groupID: groupID, invite: invite, video: video)
            applyGroupSnapshot(snapshot)
            beginPolling()
            syncRingback()
        } catch {
            fail(error.asAimError)
        }
    }

    /// 群通话进行中邀请成员（Android 的「邀请入会」）。
    ///
    /// 只做信令透传：能否邀请、是否需要审批、被邀请人是否收到推送都由服务端决定，
    /// 这里不做本地判断，只把服务端返回的“已邀请成功的 userID 列表”反馈给调用方。
    @discardableResult
    func inviteMembers(_ userIDs: [String]) async -> [String] {
        guard let current = session, current.isGroup, !current.callID.isEmpty else {
            errorText = "当前不在群通话中，无法邀请成员"
            return []
        }
        do {
            let invited = try await backend.inviteToGroupCall(callID: current.callID, userIDs: userIDs)
            errorText = nil
            if !invited.isEmpty {
                noticeText = "已邀请 \(invited.count) 位成员"
            } else if userIDs.isEmpty {
                noticeText = nil
            }
            return invited
        } catch {
            errorText = error.asAimError.displayMessage
            return []
        }
    }

    // MARK: - 媒体控制

    func setMic(_ on: Bool) async {
        do {
            try await backend.setMicrophone(on)
            micOn = on
        } catch { errorText = error.asAimError.displayMessage }
    }

    func setCamera(_ on: Bool) async {
        do {
            try await backend.setCamera(on)
            cameraOn = on
        } catch { errorText = error.asAimError.displayMessage }
    }

    func setSpeaker(_ on: Bool) async {
        do {
            try await backend.setSpeaker(on)
            speakerOn = on
            configureAudioRoute(speaker: on)
        } catch { errorText = error.asAimError.displayMessage }
    }

    func switchCamera() async {
        do { try await backend.switchCamera() } catch { errorText = error.asAimError.displayMessage }
    }

    func setVideoQuality(_ quality: String) async {
        try? await backend.setVideoQuality(quality)
    }

    // MARK: - SDK 事件

    func handle(_ event: AimEvent) {
        let type = event.type
        let payload = event.payload
        switch true {
        case type == "rtc.call.incoming":
            if let call = Self.decode(CallSnapshot.self, from: payload) { handleIncoming(call) }
        case type == "rtc.group.call.incoming":
            if let call = Self.decode(GroupCallSnapshot.self, from: payload) { handleIncomingGroup(call) }
        case type.hasPrefix("rtc.call."), type.hasPrefix("rtc.group.call."):
            if type.contains("accepted") || type.contains("connected") {
                if var current = session, current.connectedAtMs == 0 {
                    current.connectedAtMs = Self.nowMs()
                    current.stateName = "connected"
                    session = current
                    phase = .connected
                    syncRingback()
                    activateAudioSession(video: current.video)
                }
            } else if type.contains("ended") || type.contains("cancelled") || type.contains("rejected") {
                if let current = session {
                    let reason = (payload["endReason"] as? String) ?? (payload["reason"] as? String) ?? ""
                    finish(reason: reason)
                    recordHistory(for: current, status: "completed")
                }
            } else if type.contains("reconnecting") {
                mediaState = "网络异常，正在重连"
            } else if type.contains("reconnected") {
                mediaState = ""
            } else if type.contains("participant_joined") || type.contains("participant_left") {
                Task { await refreshParticipants() }
            }
        case type == "rtc.media.connected":
            mediaState = ""
        case type == "rtc.media.disconnected":
            mediaState = "媒体连接已断开"
        case type == "rtc.media.failed":
            mediaState = (payload["reason"] as? String) ?? "媒体连接失败"
        default:
            break
        }
    }

    // MARK: - 内部

    private func handleIncoming(_ call: CallSnapshot) {
        guard phase == .idle else { return }
        let peerID = call.callerID
        let name = auth.savedAccounts.first { $0.userID == peerID }?.nickname ?? peerID
        var current = CallSession(callID: call.callID, roomName: call.roomName, peerID: peerID,
                                  peerName: name, video: call.isVideo, outgoing: false,
                                  startedAtMs: call.createTime)
        current.stateName = call.stateName
        session = current
        phase = .incoming
        callKit.reportIncoming(callID: call.callID, handle: name, video: call.isVideo)
        if settings.incomingCallRingtone {
            AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
        }
    }

    private func handleIncomingGroup(_ call: GroupCallSnapshot) {
        guard phase == .idle else { return }
        session = CallSession(callID: call.callID, roomName: call.roomName, groupID: call.groupID,
                              groupName: "群通话", video: call.isVideo, outgoing: false,
                              startedAtMs: Self.nowMs())
        phase = .incoming
    }

    private func handleVoIPPush(_ payload: [AnyHashable: Any]) async {
        // PushKit 只携带 callID；具体通话状态必须回源服务端查询，绝不凭推送内容伪造通话。
        guard let callID = (payload["call_id"] as? String) ?? (payload["callID"] as? String), !callID.isEmpty else {
            return
        }
        do {
            if let call = try await backend.activeCall(), call.callID == callID, !call.terminal {
                handleIncoming(call)
            } else if let incoming = try await backend.incomingCalls().first(where: { $0.callID == callID }) {
                handleIncoming(incoming)
            }
        } catch {
            NSLog("[AIM] VoIP push resolve failed: %@", error.localizedDescription)
        }
    }

    private func applySnapshot(_ call: CallSnapshot, peerName: String? = nil) {
        var current = session ?? CallSession(callID: call.callID, peerID: call.callerID, video: call.isVideo)
        current.callID = call.callID
        current.roomName = call.roomName
        if !call.callerID.isEmpty && call.callerID != auth.session?.userID {
            current.peerID = call.callerID
        } else if !call.calleeID.isEmpty {
            current.peerID = call.calleeID
        }
        if let peerName, !peerName.isEmpty { current.peerName = peerName }
        current.video = call.isVideo
        current.startedAtMs = call.createTime
        current.connectedAtMs = call.connectedAtMs
        current.endedAtMs = call.endTime
        current.stateName = call.stateName
        current.participants = call.participants.map {
            CallParticipantInfo(userID: $0.userID, deviceID: $0.deviceID)
        }
        session = current
        if call.terminal {
            phase = .ended
        } else if call.connectedAtMs > 0 {
            phase = .connected
        } else if current.outgoing {
            phase = .outgoing
        } else {
            phase = .incoming
        }
        syncRingback()
    }

    private func applyGroupSnapshot(_ call: GroupCallSnapshot) {
        var current = session ?? CallSession(callID: call.callID, groupID: call.groupID, video: call.isVideo)
        current.callID = call.callID
        current.roomName = call.roomName
        current.groupID = call.groupID
        current.video = call.isVideo
        current.participants = call.participants.map {
            CallParticipantInfo(userID: $0.userID, deviceID: $0.deviceID, isLocal: $0.isLocal, stateName: $0.stateName)
        }
        micOn = call.localAudioEnabled
        cameraOn = call.localVideoEnabled
        // 对齐 Android：群通话 businessState=active 不代表已有人接听；只有 startedAt > 0
        // （首个其他成员真正加入）才结束主叫等待、停止回铃音并开始计时。
        let accepted = call.startedAt > 0
        if call.isEnded {
            current.endedAtMs = Self.nowMs()
            phase = .ended
        } else if current.outgoing {
            if accepted {
                if current.connectedAtMs == 0 { current.connectedAtMs = call.startedAt }
                phase = .connected
            } else {
                current.connectedAtMs = 0
                phase = .outgoing
            }
        } else if call.selfStateName.lowercased().contains("joined") || call.mediaState == "connected" {
            if current.connectedAtMs == 0 { current.connectedAtMs = call.startedAt > 0 ? call.startedAt : Self.nowMs() }
            phase = .connected
        } else {
            phase = .incoming
        }
        session = current
        syncRingback()
    }

    /// 主叫回铃音：单聊/群聊发起后、对方真正接听前循环播放 `live.wav`。
    /// 是否可听由设置与系统音量决定；iOS 静音开关由 soloAmbient 会话自动抑制。
    private func syncRingback() {
        guard let current = session,
              CallRingbackPolicy.shouldPlay(
                  outgoing: current.outgoing,
                  phaseIsOutgoing: phase == .outgoing,
                  connected: current.isConnected,
                  callID: current.callID,
                  notificationsEnabled: settings.notificationsEnabled,
                  ringtoneEnabled: settings.incomingCallRingtone,
                  outputVolume: AVAudioSession.sharedInstance().outputVolume
              ) else {
            ringbackPlayer.stop()
            return
        }
        ringbackPlayer.start(callID: current.callID)
    }

    private func beginPolling() {
        pollTask?.cancel()
        tickTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2 * 1_500_000_000)
                guard let self, !Task.isCancelled else { return }
                await self.pollOnce()
            }
        }
    }

    private func pollOnce() async {
        guard let current = session, !current.callID.isEmpty else { return }
        do {
            if current.isGroup {
                if let snapshot = try await backend.activeGroupCall(), snapshot.callID == current.callID {
                    applyGroupSnapshot(snapshot)
                } else {
                    finish(reason: "ended")
                }
            } else {
                let snapshot = try await backend.callState(callID: current.callID)
                applySnapshot(snapshot)
                if snapshot.terminal {
                    finish(reason: snapshot.endReason)
                    recordHistory(for: current, status: "completed")
                }
            }
        } catch let error as AimError where error.isAuthFailure {
            fail(error)
        } catch {
            // 轮询失败不结束通话：网络抖动时以事件与重连为准。
        }
    }

    private func refreshParticipants() async {
        guard let current = session, !current.callID.isEmpty, current.isGroup else { return }
        if let list = try? await backend.groupCallParticipants(callID: current.callID) {
            var updated = current
            updated.participants = list.map {
                CallParticipantInfo(userID: $0.userID, deviceID: $0.deviceID, isLocal: $0.isLocal, stateName: $0.stateName)
            }
            session = updated
        }
    }

    private func finish(reason: String) {
        pollTask?.cancel()
        pollTask = nil
        if var current = session {
            if current.endedAtMs == 0 { current.endedAtMs = Self.nowMs() }
            current.endReason = reason
            session = current
        }
        phase = .ended
        syncRingback()
        deactivateAudioSession()
    }

    private func recordHistory(for current: CallSession, status: String) {
        guard !current.callID.isEmpty else { return }
        let entry = CallHistoryEntry(
            callID: current.callID,
            peerID: current.peerID,
            peerName: current.displayName,
            groupID: current.groupID,
            groupName: current.groupName,
            video: current.video,
            outgoing: current.outgoing,
            groupCall: current.isGroup,
            status: status,
            startedAt: current.startedAtMs,
            endedAt: current.endedAtMs,
            durationSeconds: current.elapsedSeconds(),
            endReason: current.endReason
        )
        history.record(entry)
    }

    private func fail(_ error: AimError) {
        errorText = error.displayMessage
        if var current = session {
            current.endReason = error.displayMessage
            current.endedAtMs = Self.nowMs()
            session = current
        }
        callKit.reportEnded(callID: session?.callID ?? "")
        phase = .ended
        syncRingback()
        deactivateAudioSession()
    }

    // MARK: - 音频会话

    private func activateAudioSession(video: Bool) {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: video ? .videoChat : .voiceChat,
                                    options: [.allowBluetooth, .defaultToSpeaker, .allowBluetoothA2DP])
            try session.setActive(true)
            speakerOn = true
            try session.overrideOutputAudioPort(.speaker)
        } catch {
            NSLog("[AIM] audio session error: %@", error.localizedDescription)
        }
    }

    private func configureAudioRoute(speaker: Bool) {
        do {
            try AVAudioSession.sharedInstance().overrideOutputAudioPort(speaker ? .speaker : .none)
        } catch {
            NSLog("[AIM] audio route error: %@", error.localizedDescription)
        }
    }

    private func deactivateAudioSession() {
        tickTask?.cancel()
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    private static func decode<T: Decodable>(_ type: T.Type, from payload: [String: Any]) -> T? {
        let source: [String: Any]
        if let nested = payload["call"] as? [String: Any] {
            source = nested
        } else if let nested = payload["data"] as? [String: Any] {
            source = nested
        } else {
            source = payload
        }
        guard JSONSerialization.isValidJSONObject(source),
              let data = try? JSONSerialization.data(withJSONObject: source) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
}

// MARK: - CallKit

final class CallKitController: NSObject, CXProviderDelegate {
    var onAnswer: (() -> Void)?
    var onEnd: (() -> Void)?
    var onMuteToggle: ((Bool) -> Void)?

    private let provider: CXProvider
    private var activeCallID = UUID()

    override init() {
        let configuration = CXProviderConfiguration()
        configuration.supportsVideo = true
        configuration.maximumCallGroups = 1
        configuration.maximumCallsPerCallGroup = 1
        configuration.supportedHandleTypes = [.generic, .phoneNumber]
        configuration.includesCallsInRecents = true
        provider = CXProvider(configuration: configuration)
        super.init()
        provider.setDelegate(self, queue: nil)
    }

    func reportIncoming(callID: String, handle: String, video: Bool) {
        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: handle)
        update.hasVideo = video
        update.localizedCallerName = handle
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false
        provider.reportNewIncomingCall(with: activeCallID, update: update) { error in
            if let error { NSLog("[AIM] CallKit incoming error: %@", error.localizedDescription) }
        }
    }

    func reportOutgoing(callID: String, handle: String, video: Bool) {
        activeCallID = UUID()
        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: handle)
        update.hasVideo = video
        provider.reportOutgoingCall(with: activeCallID, startedConnectingAt: nil)
        provider.reportCall(with: activeCallID, updated: update)
    }

    func markAnswered(callID: String) {
        provider.reportOutgoingCall(with: activeCallID, connectedAt: Date())
    }

    func reportEnded(callID: String) {
        provider.reportCall(with: activeCallID, endedAt: Date(), reason: .remoteEnded)
    }

    // MARK: CXProviderDelegate

    func providerDidReset(_ provider: CXProvider) {
        onEnd?()
    }

    func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        onAnswer?()
        action.fulfill()
    }

    func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        onEnd?()
        action.fulfill()
    }

    func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        onMuteToggle?(action.isMuted)
        action.fulfill()
    }

    func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        try? audioSession.setActive(true)
    }

    func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        try? audioSession.setActive(false, options: [.notifyOthersOnDeactivation])
    }
}

// MARK: - PushKit

/// VoIP 推送注册。Apple 要求 VoIP 推送必须紧跟 CallKit 上报来电，
/// 否则系统会限制该 App 的 VoIP 推送配额；这里只做注册与解析，不做假来电。
final class PushKitController: NSObject, PKPushRegistryDelegate {
    var onVoIPToken: ((String) -> Void)?
    var onIncomingPush: (([AnyHashable: Any]) -> Void)?

    private var registry: PKPushRegistry?

    override init() {
        super.init()
        let registry = PKPushRegistry(queue: .main)
        registry.delegate = self
        registry.desiredPushTypes = [.voIP]
        self.registry = registry
    }

    func pushRegistry(_ registry: PKPushRegistry, didUpdate credentials: PKPushCredentials, for type: PKPushType) {
        let token = credentials.token.map { String(format: "%02x", $0) }.joined()
        onVoIPToken?(token)
    }

    func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
        NSLog("[AIM] VoIP push token invalidated")
    }

    func pushRegistry(_ registry: PKPushRegistry,
                      didReceiveIncomingPushWith payload: PKPushPayload,
                      for type: PKPushType,
                      completion: @escaping () -> Void) {
        onIncomingPush?(payload.dictionaryPayload)
        completion()
    }
}
