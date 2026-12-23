import SwiftUI

struct CallView: View {
    @EnvironmentObject private var calls: CallManager
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.dismiss) private var dismiss

    @State private var showInvite = false

    var body: some View {
        ZStack {
            background
            VStack(spacing: 0) {
                header
                Spacer(minLength: 0)
                if let session = calls.session, calls.phase == .connected, session.video {
                    videoArea(session)
                } else {
                    avatarArea
                }
                Spacer(minLength: 0)
                if let error = calls.errorText {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.9))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 8)
                }
                if let notice = calls.noticeText {
                    Text(notice)
                        .font(.footnote)
                        .foregroundStyle(.green.opacity(0.9))
                        .padding(.bottom, 8)
                }
                controls
            }
            .padding(.vertical, 24)
        }
        .statusBarHidden(false)
        .sheet(isPresented: $showInvite) {
            if let session = calls.session, session.isGroup, !session.groupID.isEmpty {
                GroupCallInviteView(groupID: session.groupID,
                                    excludedUserIDs: Set(session.participants.map { $0.userID })) { userIDs in
                    Task { await calls.inviteMembers(userIDs) }
                }
            }
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var background: some View {
        LinearGradient(colors: [Color(red: 0.10, green: 0.12, blue: 0.18),
                                Color(red: 0.05, green: 0.06, blue: 0.10)],
                       startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
    }

    private var header: some View {
        VStack(spacing: 6) {
            Text(calls.session?.displayName ?? "通话")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
            if let session = calls.session {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(statusText(session: session, now: context.date))
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.75))
                }
            }
            if !calls.mediaState.isEmpty {
                Text(calls.mediaState)
                    .font(.caption2)
                    .foregroundStyle(.orange)
            }
            if let session = calls.session, session.isGroup, !session.participants.isEmpty {
                Text("\(session.participants.count) 人在通话中")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
        .padding(.top, 8)
    }

    private var avatarArea: some View {
        VStack(spacing: 14) {
            AvatarView(url: "", name: calls.session?.displayName ?? "AIM", size: 108)
            if let session = calls.session {
                Text(session.video ? "视频通话" : "语音通话")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
    }

    @ViewBuilder
    private func videoArea(_ session: CallSession) -> some View {
        ZStack {
            if session.isGroup {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(session.participants) { participant in
                        ParticipantTile(participant: participant, room: calls.mediaRoom)
                    }
                    if session.participants.isEmpty {
                        ParticipantTile(participant: CallParticipantInfo(userID: env.auth.session?.userID ?? "我", isLocal: true), room: calls.mediaRoom)
                    }
                }
                .padding(.horizontal, 12)
            } else {
                LiveKitSurface(room: calls.mediaRoom, local: false)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        LiveKitSurface(room: calls.mediaRoom, local: true)
                            .frame(width: 96, height: 132)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.white.opacity(0.2)))
                            .padding(10)
                    }
                    .padding(.horizontal, 12)
            }
        }
        .frame(maxHeight: 460)
    }

    private var controls: some View {
        VStack(spacing: 18) {
            switch calls.phase {
            case .incoming:
                HStack(spacing: 60) {
                    controlButton(title: "拒绝", icon: "phone.down.fill", tint: .red) {
                        Task { await calls.reject() }
                    }
                    controlButton(title: "接听", icon: calls.session?.video == true ? "video.fill" : "phone.fill", tint: .green) {
                        Task { await calls.answer() }
                    }
                }
            case .outgoing:
                HStack(spacing: 40) {
                    toggleButton(title: "麦克风", icon: calls.micOn ? "mic.fill" : "mic.slash.fill", active: calls.micOn) {
                        Task { await calls.setMic(!calls.micOn) }
                    }
                    controlButton(title: "取消", icon: "phone.down.fill", tint: .red) {
                        Task { await calls.hangUp() }
                    }
                }
            case .connected:
                VStack(spacing: 18) {
                    HStack(spacing: 28) {
                        toggleButton(title: "麦克风", icon: calls.micOn ? "mic.fill" : "mic.slash.fill", active: calls.micOn) {
                            Task { await calls.setMic(!calls.micOn) }
                        }
                        if calls.session?.video == true {
                            toggleButton(title: "摄像头", icon: calls.cameraOn ? "video.fill" : "video.slash.fill", active: calls.cameraOn) {
                                Task { await calls.setCamera(!calls.cameraOn) }
                            }
                            toggleButton(title: "翻转", icon: "arrow.triangle.2.circlepath.camera", active: true) {
                                Task { await calls.switchCamera() }
                            }
                        }
                        toggleButton(title: "扬声器", icon: calls.speakerOn ? "speaker.wave.2.fill" : "ear.fill", active: calls.speakerOn) {
                            Task { await calls.setSpeaker(!calls.speakerOn) }
                        }
                        if calls.session?.isGroup == true {
                            toggleButton(title: "邀请", icon: "person.badge.plus", active: true) {
                                showInvite = true
                            }
                        }
                    }
                    controlButton(title: "挂断", icon: "phone.down.fill", tint: .red) {
                        Task { await calls.hangUp() }
                    }
                }
            default:
                controlButton(title: "关闭", icon: "xmark", tint: .gray) {
                    calls.reset()
                    dismiss()
                }
            }
        }
        .padding(.bottom, 10)
    }

    private func controlButton(title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 64, height: 64)
                    .background(tint, in: Circle())
                Text(title).font(.caption2).foregroundStyle(.white.opacity(0.8))
            }
        }
        .buttonStyle(.plain)
    }

    private func toggleButton(title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(active ? Color.white : Color.white.opacity(0.55))
                    .frame(width: 54, height: 54)
                    .background(Color.white.opacity(active ? 0.18 : 0.10), in: Circle())
                Text(title).font(.caption2).foregroundStyle(.white.opacity(0.7))
            }
        }
        .buttonStyle(.plain)
    }

    private func statusText(session: CallSession, now: Date) -> String {
        switch calls.phase {
        case .incoming: return session.video ? "邀请你视频通话…" : "邀请你语音通话…"
        case .outgoing: return "正在呼叫…"
        case .connected:
            return Formatters.clock(session.elapsedSeconds(now: now))
        case .ended:
            return session.endReason.isEmpty ? "通话已结束" : "通话已结束（\(session.endReason)）"
        case .idle:
            return ""
        }
    }
}

struct ParticipantTile: View {
    let participant: CallParticipantInfo
    let room: AnyObject?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.08))
            LiveKitSurface(room: room, local: participant.isLocal, identity: participant.userID)
            VStack {
                Spacer()
                Text(participant.displayName)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.bottom, 6)
            }
        }
        .frame(height: 150)
    }
}
