import Foundation

/// 通话记录（本地，按账号隔离）。
///
/// 通话记录属于“这台设备上的活动历史”，SDK 不提供云端通话记录接口，
/// 因此按 `localAccountID` 分目录保存，A 账号看不到 B 账号的记录。
@MainActor
final class CallHistoryStore: ObservableObject {
    @Published private(set) var entries: [CallHistoryEntry] = []

    private var directory: URL?
    private var fileURL: URL?
    private let limit = 200

    func bind(localAccountID: String) {
        guard !localAccountID.isEmpty else { return }
        let dir = AppPaths.localAccountDir(localAccountID)
        directory = dir
        fileURL = dir.appendingPathComponent("call-history.json")
        load()
    }

    private func load() {
        guard let fileURL, let data = try? Data(contentsOf: fileURL),
              let list = try? JSONDecoder().decode([CallHistoryEntry].self, from: data) else {
            entries = []
            return
        }
        entries = list.sorted { $0.startedAt > $1.startedAt }
    }

    private func persist() {
        guard let fileURL, let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL, options: [.atomic])
    }

    func record(_ entry: CallHistoryEntry) {
        guard directory != nil, !entry.callID.isEmpty else { return }
        if let idx = entries.firstIndex(where: { $0.callID == entry.callID }) {
            entries[idx] = entry
        } else {
            entries.insert(entry, at: 0)
        }
        if entries.count > limit { entries = Array(entries.prefix(limit)) }
        persist()
    }

    func update(callID: String, mutate: (inout CallHistoryEntry) -> Void) {
        guard let idx = entries.firstIndex(where: { $0.callID == callID }) else { return }
        mutate(&entries[idx])
        persist()
    }

    func removeAll() {
        entries = []
        persist()
    }

    /// 删除单条记录（对齐 Android 通话记录的长按删除）。
    func remove(callID: String) {
        entries.removeAll { $0.callID == callID }
        persist()
    }

    func entries(with userID: String) -> [CallHistoryEntry] {
        entries.filter { $0.peerID == userID || $0.groupID == userID }
    }
}
