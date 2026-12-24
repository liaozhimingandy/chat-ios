import Foundation

struct ContactSection: Identifiable {
    var id: String { title }
    let title: String
    let friends: [Friend]
}

@MainActor
final class ContactsViewModel: ObservableObject {
    @Published private(set) var friends: [Friend] = []
    @Published private(set) var groups: [GroupInfo] = []
    @Published private(set) var applications: [FriendRequest] = []
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?
    @Published var searchText = ""

    private weak var env: AppEnvironment?
    private var backend: AIMBackend { env?.auth.backend ?? SDKAvailability.makeBackend() }

    init() {}

    func bind(_ env: AppEnvironment) { self.env = env }

    var pendingCount: Int { applications.filter { $0.isPending }.count }

    var sections: [ContactSection] {
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let filtered = keyword.isEmpty
            ? friends
            : friends.filter { $0.displayName.lowercased().contains(keyword) || $0.friendUserID.lowercased().contains(keyword) }
        let grouped = Dictionary(grouping: filtered) { Self.sectionTitle(for: $0.displayName) }
        return grouped
            .map { ContactSection(title: $0.key, friends: $0.value.sorted { $0.displayName < $1.displayName }) }
            .sorted { lhs, rhs in
                if lhs.title == "#" { return false }
                if rhs.title == "#" { return true }
                return lhs.title < rhs.title
            }
    }

    func load() async {
        guard let env, env.auth.phase == .signedIn else { return }
        isLoading = friends.isEmpty
        defer { isLoading = false }
        do {
            async let friendList = backend.friends()
            async let groupList = backend.groups()
            async let applicationList = backend.friendApplications()
            friends = try await friendList
            groups = try await groupList
            applications = try await applicationList
            errorMessage = nil
            await env.refreshBadges()
        } catch {
            let aim = error.asAimError
            errorMessage = aim.displayMessage
            if aim.isAuthFailure { env.auth.handleAuthFailure("登录状态已失效，请重新登录") }
        }
    }

    func respond(_ application: FriendRequest, accept: Bool) async {
        do {
            try await backend.respondFriendApplication(fromUserID: application.fromUserID,
                                                       accept: accept,
                                                       message: accept ? "已通过" : "已拒绝")
            await load()
        } catch {
            errorMessage = error.asAimError.displayMessage
        }
    }

    func deleteFriend(_ friend: Friend) async {
        do {
            try await backend.deleteFriend(userID: friend.friendUserID)
            friends.removeAll { $0.friendUserID == friend.friendUserID }
        } catch {
            errorMessage = error.asAimError.displayMessage
        }
    }

    func updateRemark(_ friend: Friend, remark: String) async {
        do {
            try await backend.updateFriend(userID: friend.friendUserID, remark: remark)
            await load()
        } catch {
            errorMessage = error.asAimError.displayMessage
        }
    }

    /// 用户名格式（与服务端 `username` 包一致，仅用于判断输入走哪条查询路径）。
    static func looksLikeUserName(_ value: String) -> Bool {
        value.range(of: "^[A-Za-z][A-Za-z0-9_]{2,31}$", options: .regularExpression) != nil
    }

    /// 添加好友：支持输入用户名或用户 ID。
    ///
    /// 用户名先经服务端精确解析成 userID 再加好友——userID 才是唯一稳定的关联键，
    /// 用户名只是公开标识，不参与任何身份关联。解析不到就明确报错，不猜测。
    func addFriend(userID: String, message: String) async -> Bool {
        let raw = userID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else {
            errorMessage = "请输入对方用户名或用户 ID"
            return false
        }
        var id = raw
        if Self.looksLikeUserName(raw) {
            do {
                guard let user = try await backend.searchUser(byUserName: raw), !user.userID.isEmpty else {
                    errorMessage = "没有找到用户名为「\(raw)」的用户"
                    return false
                }
                id = user.userID
            } catch {
                errorMessage = error.asAimError.displayMessage
                return false
            }
        }
        do {
            try await backend.addFriend(userID: id, message: message.isEmpty ? "你好" : message)
            return true
        } catch {
            errorMessage = error.asAimError.displayMessage
            return false
        }
    }

    /// 按用户名精确搜索（用于「添加朋友」里的查询预览）。
    func findUser(byUserName userName: String) async -> AimUser? {
        guard Self.looksLikeUserName(userName) else { return nil }
        return try? await backend.searchUser(byUserName: userName)
    }

    func addToBlacklist(_ userID: String) async -> Bool {
        do {
            try await backend.addBlack(userID: userID)
            return true
        } catch {
            errorMessage = error.asAimError.displayMessage
            return false
        }
    }

    /// 中文按拼音首字母分组，其它走首字母，非字母归到 `#`。
    static func sectionTitle(for name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.unicodeScalars.first else { return "#" }
        if CharacterSet.letters.contains(first) && first.isASCII {
            return String(Character(first)).uppercased()
        }
        let latin = trimmed.applyingTransform(.toLatin, reverse: false)?
            .applyingTransform(.stripDiacritics, reverse: false) ?? trimmed
        guard let head = latin.uppercased().first, head.isASCII, head.isLetter else { return "#" }
        return String(head)
    }
}
