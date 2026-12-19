import Foundation

/// この端末でサインインしたことのある人。id は Cognito の sub。
struct Account: Sendable, Equatable, Identifiable, Hashable {
    let id: String
    var email: String
    /// 登録なしで試せるデモのアカウント。
    var isPublicDemo = false
}

/// サインインした人ごとのトークンを持ち、切れていたら更新する。
/// いくつものアカウントを持てる。どれを使うかは呼ぶ側が決める（AppModel の「いまのアカウント」）。
/// 同じアカウントの更新が並んで呼ばれても、更新は 1 回にする。
actor SessionStore {
    /// 1 アカウントだけを持っていたころの Keychain の名前。最初に読んだとき、新しい置き方に移す。
    static let legacyName = "tokens"

    private let vault: TokenVault
    private let client: CognitoTokenClient?
    private let demo: (any DemoSigningIn)?
    private var sessions: [String: TokenSet]
    private var refreshing: [String: Task<TokenSet, Error>] = [:]

    init(config: AppConfig, vault: TokenVault = KeychainStore(), demo: (any DemoSigningIn)? = nil) {
        self.vault = vault
        self.client = config.isComplete ? CognitoTokenClient(config: config) : nil
        self.demo = demo ?? config.apiBaseURL.map { PublicDemoClient(baseURL: $0) }
        var loaded = vault.loadAll()
        if let legacy = loaded.removeValue(forKey: Self.legacyName) {
            if let id = legacy.subject {
                vault.save(legacy, as: id)
                loaded[id] = legacy
            }
            vault.delete(Self.legacyName)
        }
        self.sessions = loaded
    }

    /// 持っているアカウント。メールアドレスの順。
    var accounts: [Account] {
        sessions
            .map { Account(id: $0.key, email: $0.value.email ?? "", isPublicDemo: $0.value.isPublicDemo) }
            .sorted { ($0.email, $0.id) < ($1.email, $1.id) }
    }

    func tokens(for id: String) -> TokenSet? { sessions[id] }

    /// サインインで受け取ったトークンを置き、そのアカウントの id を返す。同じ人なら置き換える。
    func store(_ tokens: TokenSet) throws -> String {
        guard let id = tokens.subject else { throw AuthError.invalidResponse }
        put(tokens, for: id)
        return id
    }

    func accessToken(for id: String, forceRefresh: Bool = false) async throws -> String {
        guard let tokens = sessions[id] else { throw AuthError.signedOut }
        if !forceRefresh && !tokens.isExpired() { return tokens.accessToken }
        return try await refresh(tokens, for: id).accessToken
    }

    private func refresh(_ old: TokenSet, for id: String) async throws -> TokenSet {
        if let running = refreshing[id] { return try await running.value }
        let task: Task<TokenSet, Error>
        if old.isPublicDemo {
            // デモのトークンは更新できないので、デモの入口からもう一度受け取る。
            guard let demo else { throw AuthError.notConfigured }
            task = Task {
                do {
                    return try await demo.signIn()
                } catch AuthError.busy {
                    // 混んでいるだけ。サインアウトさせず、つながらなかったときと同じにする。
                    throw AuthError.network
                }
            }
        } else {
            guard let client else { throw AuthError.notConfigured }
            task = Task { try await client.refresh(old) }
        }
        refreshing[id] = task
        defer { refreshing[id] = nil }
        do {
            let next = try await task.value
            // 更新を待つあいだにサインアウトしていたら、置き直さない。
            if sessions[id] != nil { put(next, for: id) }
            return next
        } catch AuthError.rejected {
            // refresh token が使えない。このアカウントは、もう一度サインインしてもらう。
            remove(id)
            throw AuthError.signedOut
        }
    }

    /// このアカウントだけサインアウトする。ほかのアカウントはそのまま残る。
    func signOut(_ id: String) async {
        // デモのトークンはアプリの窓口のものではないので、取り消しは送らない。
        if let tokens = sessions[id], !tokens.isPublicDemo, let client { await client.revoke(tokens) }
        remove(id)
    }

    /// サインインが切れたアカウントを手元から外す（取り消しの通信はしない）。
    func forget(_ id: String) {
        remove(id)
    }

    private func put(_ tokens: TokenSet, for id: String) {
        sessions[id] = tokens
        vault.save(tokens, as: id)
    }

    private func remove(_ id: String) {
        sessions[id] = nil
        vault.delete(id)
    }
}
