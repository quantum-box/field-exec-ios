import Foundation
import Testing
@testable import FieldExec

/// ひとつの端末で、いくつものアカウントを持って切り替える。
@MainActor
struct AccountTests {
    private let config = AppConfig(
        cognitoDomain: "auth.example.com", cognitoClientId: "client", cognitoRedirectScheme: "fieldexec",
        apiScheme: "https", apiHost: "api.example.com", listOperatorId: "op", platformId: "pf"
    )

    @Test func IDトークンから人のIDとメールを読む() {
        let tokens = Self.tokens(sub: "u-1", email: "a@example.com")
        #expect(tokens.subject == "u-1")
        #expect(tokens.email == "a@example.com")
    }

    @Test func 起動時に前回のプレビューだけを片付ける() async throws {
        let (app, _, _) = makeApp()
        let files = ReportFiles(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { files.clear() }
        let pdf = try files.save(Data("old".utf8), name: "日報.pdf")
        let excel = try files.save(Data("old".utf8), name: "日報.xlsx")
        await app.bootstrap(reportFiles: files)
        #expect(!FileManager.default.fileExists(atPath: pdf.path))
        #expect(!FileManager.default.fileExists(atPath: excel.path))

        // すでに起動していれば、ルート画面が戻っても表示中のものは消さない。
        let current = try files.save(Data("new".utf8), name: "日報.pdf")
        await app.bootstrap(reportFiles: files)
        #expect(try Data(contentsOf: current) == Data("new".utf8))
    }

    @Test func 二人目でサインインしても一人目は残り切り替えられる() async throws {
        let (app, _, defaults) = makeApp()
        await app.bootstrap()
        #expect(app.phase == .signedOut)

        try await app.didSignIn(Self.tokens(sub: "u-a", email: "a@example.com"))
        app.choose(Self.tenant("t-a"))
        try await app.didSignIn(Self.tokens(sub: "u-b", email: "b@example.com"))

        #expect(app.accounts.map(\.email) == ["a@example.com", "b@example.com"])
        #expect(app.email == "b@example.com")
        // 会社はアカウントごとに覚えている。b はまだ選んでいない。
        #expect(app.phase == .choosingTenant)
        #expect(defaults.string(forKey: AppModel.activeAccountKey) == "u-b")

        app.switchAccount(to: "u-a")
        #expect(app.email == "a@example.com")
        #expect(app.phase == .ready(Self.tenant("t-a")))
    }

    @Test func 選んだダッシュボードは人と会社ごとに覚えてサインアウトで消す() async throws {
        let (app, vault, defaults) = makeApp()
        let first = Self.tenant("t-a")
        let other = Self.tenant("t-b")
        await app.bootstrap()
        try await app.didSignIn(Self.tokens(sub: "u-a", email: "a@example.com"))
        app.choose(first)
        app.rememberDashboard("daily", for: first)
        app.choose(other)
        app.rememberDashboard("monthly", for: other)
        let again = AppModel(config: config, defaults: defaults, vault: vault)
        await again.bootstrap()
        #expect(again.lastDashboard(for: first) == "daily")
        #expect(again.lastDashboard(for: other) == "monthly")
        try await again.didSignIn(Self.tokens(sub: "u-b", email: "b@example.com"))
        again.choose(first)
        #expect(again.lastDashboard(for: first) == nil)
        again.rememberDashboard("sales", for: first)
        again.switchAccount(to: "u-a")
        #expect(again.lastDashboard(for: first) == "daily")
        await again.signOut()
        #expect(again.lastDashboard(for: first) == "sales")
        try await again.didSignIn(Self.tokens(sub: "u-a", email: "a@example.com"))
        #expect(again.lastDashboard(for: first) == nil)
    }

    @Test func 同じ人で入り直しても二重にならない() async throws {
        let (app, vault, _) = makeApp()
        await app.bootstrap()
        try await app.didSignIn(Self.tokens(sub: "u-a", email: "a@example.com", access: "old"))
        try await app.didSignIn(Self.tokens(sub: "u-a", email: "a@example.com", access: "new"))
        #expect(app.accounts.count == 1)
        #expect(vault.loadAll()["u-a"]?.accessToken == "new")
    }

    @Test func サインアウトはいまの人だけで残った人に切り替わる() async throws {
        let (app, vault, defaults) = makeApp()
        await app.bootstrap()
        try await app.didSignIn(Self.tokens(sub: "u-a", email: "a@example.com"))
        try await app.didSignIn(Self.tokens(sub: "u-b", email: "b@example.com"))
        let drafts = ReportDraftStore(defaults: defaults)
        let draft = ReportDraftStore.Draft(form: ReportForm(), baseVersion: nil)
        drafts.save(draft, for: "a@example.com:op:s:d:t")
        drafts.save(draft, for: "b@example.com:op:s:d:t")

        await app.signOut()

        #expect(app.accounts.map(\.id) == ["u-a"])
        #expect(app.accountId == "u-a")
        #expect(vault.loadAll().keys.sorted() == ["u-a"])
        // 書きかけは、出た人の分だけ消える。
        #expect(drafts.load("b@example.com:op:s:d:t") == nil)
        #expect(drafts.load("a@example.com:op:s:d:t") != nil)

        await app.signOut()
        #expect(app.accounts.isEmpty)
        #expect(app.phase == .signedOut)
    }

    @Test func 切れた人はサインインの画面に戻りほかの人を選べる() async throws {
        let (app, _, _) = makeApp()
        await app.bootstrap()
        try await app.didSignIn(Self.tokens(sub: "u-a", email: "a@example.com"))
        try await app.didSignIn(Self.tokens(sub: "u-b", email: "b@example.com"))

        app.sessionExpired()
        await waitUntil { app.phase == .signedOut }

        #expect(app.accounts.map(\.id) == ["u-a"])
        #expect(app.signInError != nil)
        app.switchAccount(to: "u-a")
        #expect(app.phase == .choosingTenant)
        #expect(app.signInError == nil)
    }

    @Test func 次に開いたときは最後に使った人で入る() async throws {
        let vault = MemoryVault()
        let defaults = Self.freshDefaults()
        let first = AppModel(config: config, defaults: defaults, vault: vault)
        await first.bootstrap()
        try await first.didSignIn(Self.tokens(sub: "u-a", email: "a@example.com"))
        try await first.didSignIn(Self.tokens(sub: "u-b", email: "b@example.com"))
        first.switchAccount(to: "u-a")

        let again = AppModel(config: config, defaults: defaults, vault: vault)
        await again.bootstrap()
        #expect(again.accountId == "u-a")
        #expect(again.accounts.count == 2)
    }

    @Test func 一人だけのころのトークンと会社を引き継ぐ() async throws {
        let legacy = Self.tokens(sub: "u-old", email: "old@example.com")
        let vault = MemoryVault([SessionStore.legacyName: legacy])
        let defaults = Self.freshDefaults()
        defaults.set(try JSONEncoder().encode(Self.tenant("t-old")), forKey: "FieldExec.selectedTenant")

        let app = AppModel(config: config, defaults: defaults, vault: vault)
        await app.bootstrap()

        #expect(app.accountId == "u-old")
        #expect(app.phase == .ready(Self.tenant("t-old")))
        #expect(vault.loadAll().keys.sorted() == ["u-old"])
        #expect(defaults.data(forKey: "FieldExec.selectedTenant") == nil)
    }

    // MARK: 道具

    private func makeApp() -> (AppModel, MemoryVault, UserDefaults) {
        let vault = MemoryVault()
        let defaults = Self.freshDefaults()
        return (AppModel(config: config, defaults: defaults, vault: vault), vault, defaults)
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<100 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private static func freshDefaults() -> UserDefaults {
        let name = "AccountTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private static func tenant(_ id: String) -> Tenant {
        Tenant(id: id, name: "会社 \(id)", platformId: nil)
    }

    static func tokens(sub: String, email: String, access: String = "access") -> TokenSet {
        let payload = try! JSONSerialization.data(withJSONObject: ["sub": sub, "email": email])
        let body = payload.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return TokenSet(
            accessToken: access,
            idToken: "e30.\(body).sig",
            refreshToken: "refresh-\(sub)",
            expiresAt: Date().addingTimeInterval(3600)
        )
    }
}
