import SwiftUI

/// 群通话进行中的「邀请成员」选择页。
///
/// 只负责选人：成员列表来自 SDK 的群成员查询，已经在通话里的人（以及自己）不再出现在候选里，
/// 是否真能邀请成功由服务端信令决定，结果通过 `CallManager.inviteMembers` 回传。
struct GroupCallInviteView: View {
    let groupID: String
    let excludedUserIDs: Set<String>
    /// 选完人后回传给调用方（由 CallView 调 `CallManager.inviteMembers`）。
    let onInvite: ([String]) -> Void

    @EnvironmentObject private var auth: AuthRepository
    @Environment(\.dismiss) private var dismiss

    @State private var members: [GroupMember] = []
    @State private var selected: Set<String> = []
    @State private var loading = true
    @State private var error: String?

    private var me: String { auth.session?.userID ?? "" }

    private var candidates: [GroupMember] {
        members.filter { $0.userID != me && !excludedUserIDs.contains($0.userID) }
    }

    var body: some View {
        NavigationStack {
            List {
                if let error {
                    Section {
                        Text(error).font(.footnote).foregroundStyle(.red)
                        Button("重试") { Task { await load() } }
                    }
                }

                if loading {
                    HStack { ProgressView(); Text("加载群成员…").font(.footnote) }
                } else if candidates.isEmpty {
                    Text("没有可邀请的成员（可能都已在通话中）")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Section {
                        ForEach(candidates) { member in
                            Button {
                                if selected.contains(member.userID) {
                                    selected.remove(member.userID)
                                } else {
                                    selected.insert(member.userID)
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: selected.contains(member.userID)
                                          ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selected.contains(member.userID)
                                                         ? Color.accentColor : Color.secondary)
                                    AvatarView(url: member.faceURL, name: member.displayName, size: 34)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(member.displayName).foregroundStyle(.primary)
                                        Text(member.roleLabel)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    } footer: {
                        Text("被邀请人会收到群通话邀请，是否入会由对方决定。")
                    }
                }
            }
            .navigationTitle("邀请成员")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("邀请(\(selected.count))") {
                        submit()
                    }
                    .disabled(selected.isEmpty)
                }
            }
            .task { await load() }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            members = try await auth.backend.groupMembers(groupID: groupID)
            error = nil
        } catch {
            self.error = error.asAimError.displayMessage
        }
    }

    private func submit() {
        onInvite(Array(selected))
        dismiss()
    }
}
