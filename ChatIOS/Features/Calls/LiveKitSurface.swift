#if canImport(LiveKit)
import LiveKit
#endif
import SwiftUI

/// 通话画面承载视图。
///
/// 视频渲染依赖 LiveKit SDK（由 AIM SDK 的 `AIMMediaEngine` 持有 Room）。
/// 当 LiveKit 未链接时，只显示占位说明——不伪造画面。
struct LiveKitSurface: View {
    let room: AnyObject?
    var local: Bool = false
    var identity: String? = nil

    var body: some View {
        #if canImport(LiveKit)
        if let track = Self.videoTrack(room: room, local: local, identity: identity) {
            SwiftUIVideoView(track, contentMode: local ? .fill : .fill)
                .background(Color.black)
        } else {
            placeholder
        }
        #else
        placeholder
        #endif
    }

    private var placeholder: some View {
        ZStack {
            Color.black.opacity(0.45)
            VStack(spacing: 6) {
                Image(systemName: local ? "video.fill" : "person.crop.rectangle")
                    .font(.title3)
                    .foregroundStyle(.white.opacity(0.55))
                if !liveKitLinked {
                    Text("视频画面需链接 LiveKit")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
        }
    }

    private var liveKitLinked: Bool {
        #if canImport(LiveKit)
        return true
        #else
        return false
        #endif
    }

    #if canImport(LiveKit)
    private static func videoTrack(room: AnyObject?, local: Bool, identity: String?) -> VideoTrack? {
        guard let room = room as? Room else { return nil }
        if local {
            return room.localParticipant?.firstCameraVideoTrack
        }
        let participants = Array(room.remoteParticipants.values)
        let target: RemoteParticipant?
        if let identity, !identity.isEmpty {
            target = participants.first { $0.identity.stringValue == identity }
        } else {
            target = participants.first
        }
        return target?.firstCameraVideoTrack
    }
    #endif
}
