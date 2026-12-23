import SwiftUI

/// 聊天内「查找聊天记录」。
///
/// 数据来源是本地已持久化的消息：SDK Core 的 `im.history` 读的就是本地消息表，
/// 因此这里按游标向上翻页（上限 `maxScan` 条）后在客户端过滤关键词，
/// 离线可用，也不假称服务端全文检索。
struct ChatSearchView: View {
    let target: ChatTarget
    let onSelect: (ChatMessage) -> Void

    @EnvironmentObject private var auth: AuthRepository
    @Environment(\.dismiss) private var dismiss

    @State private var keyword = ""
    @State private var filter: HistoryFilter = .all
    @State private var results: [ChatMessage] = []
    @State private var searching = false
    @State private var hasSearched = false
    @State private var error: String?

    private var trimmed: String {
        keyword.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("筛选", selection: $filter) {
                    ForEach(HistoryFilter.allCases) { item in
                        Text(item.label).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                content
            }
            .navigationTitle("查找聊天记录")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $keyword, placement: .navigationBarDrawer(displayMode: .always), prompt: "输入关键词")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .task(id: keyword) {
                guard !trimmed.isEmpty || filter != .all else {
                    results = []
                    hasSearched = false
                    return
                }
                // 输入防抖：连续输入时只跑最后一次。
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled else { return }
                await run()
            }
            .onChange(of: filter) { _ in
                Task { await run() }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if searching {
            VStack(spacing: 10) {
                ProgressView()
                Text("正在本地聊天记录中检索…").font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error {
            VStack(spacing: 12) {
                Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
                Button("重试") { Task { await run() } }.buttonStyle(.bordered)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !hasSearched {
            VStack(spacing: 6) {
                Image(systemName: "text.magnifyingglass").font(.largeTitle).foregroundStyle(.tertiary)
                Text("输入关键词，搜索本机已同步的聊天记录").font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if results.isEmpty {
            Text("没有匹配的消息")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                Section {
                    ForEach(results) { message in
                        Button {
                            onSelect(message)
                            dismiss()
                        } label: {
                            row(message)
                        }
                        .buttonStyle(.plain)
                    }
                } footer: {
                    Text("结果来自本机已同步的消息（最多 200 条）。更早的记录请先在聊天里向上加载。")
                        .font(.caption2)
                }
            }
            .listStyle(.plain)
        }
    }

    private func row(_ message: ChatMessage) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(senderName(message))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Text(Formatters.chatTimestamp(message.sendTime))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Text(message.highlighted(trimmed))
                .font(.callout)
                .lineLimit(3)
        }
        .padding(.vertical, 2)
    }

    private func senderName(_ message: ChatMessage) -> String {
        let me = auth.session?.userID ?? ""
        if message.isMine(me) { return "我" }
        if !message.senderNickname.isEmpty { return message.senderNickname }
        return message.sendID
    }

    private func run() async {
        guard !trimmed.isEmpty || filter != .all else {
            results = []
            hasSearched = false
            return
        }
        searching = true
        defer { searching = false }
        do {
            let found = try await auth.backend.searchHistory(conversationID: target.conversationID,
                                                             keyword: trimmed,
                                                             filter: filter,
                                                             maxScan: 300)
            results = found
            error = nil
            hasSearched = true
        } catch {
            self.error = error.asAimError.displayMessage
            results = []
            hasSearched = true
        }
    }
}
