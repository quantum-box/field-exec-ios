import Foundation
import Testing
@testable import FieldExec

/// だれでも入れるデモのアカウントで入り、デモの会社を開く。トークンが切れたら入口からもらい直す。
@MainActor
struct DemoAccountTests {
    private let config = AppConfig(
        cognitoDomain: "auth.example.com", cognitoClientId: "client", cognitoRedirectScheme: "fieldexec",
        apiScheme: "https", apiHost: "api.example.com", listOperatorId: "op", platformId: "pf"
    )

    @Test func デモで入るとデモの会社を開く() async {
        let demo = FakeDemo(tokens: Self.demoTokens(access: "first"))
        let app = AppModel(config: config, defaults: Self.freshDefaults(), vault: MemoryVault(), demoSignIn: demo)
        await app.bootstrap()

        await app.signInWithPublicDemo()

        #expect(app.account?.isPublicDemo == true)
        #expect(app.phase == .choosingTenant)
        let demoTenant = Tenant(id: "t-demo", name: "デモの会社", platformId: "pf-demo", slug: PublicDemoClient.tenantSlug)
        app.openPendingTenant(from: [Tenant(id: "t-other", name: "ほかの会社", platformId: nil), demoTenant])
        #expect(app.phase == .ready(demoTenant))

        // 自分で「会社を替える」を押したときは、デモの会社に戻さない。
        app.switchTenant()
        app.openPendingTenant(from: [demoTenant])
        #expect(app.phase == .choosingTenant)
    }

    @Test func デモが混んでいたら待ってほしいと出す() async {
        let demo = FakeDemo(tokens: nil, error: .busy)
        let app = AppModel(config: config, defaults: Self.freshDefaults(), vault: MemoryVault(), demoSignIn: demo)
        await app.bootstrap()

        await app.signInWithPublicDemo()

        #expect(app.account == nil)
        #expect(app.signInError == AuthError.busy.errorDescription)
    }

    @Test func デモのトークンが切れたらデモの入口からもらい直す() async throws {
        var expired = Self.demoTokens(access: "old")
        expired.expiresAt = Date().addingTimeInterval(-10)
        let demo = FakeDemo(tokens: Self.demoTokens(access: "new"))
        let store = SessionStore(config: config, vault: MemoryVault(), demo: demo)
        let id = try await store.store(expired)

        let token = try await store.accessToken(for: id)

        #expect(token == "new")
        #expect(await demo.calls == 1)
        #expect(await store.tokens(for: id)?.isPublicDemo == true)
    }

    @Test func デモが混んでいてもサインアウトさせない() async throws {
        var expired = Self.demoTokens(access: "old")
        expired.expiresAt = Date().addingTimeInterval(-10)
        let demo = FakeDemo(tokens: nil, error: .busy)
        let store = SessionStore(config: config, vault: MemoryVault(), demo: demo)
        let id = try await store.store(expired)

        await #expect(throws: AuthError.network) { try await store.accessToken(for: id) }
        #expect(await store.tokens(for: id) != nil)
    }

    @Test func サインインしたままデモの会社に入っても元のアカウントは残る() async throws {
        let demo = FakeDemo(tokens: Self.demoTokens(access: "first"))
        let app = AppModel(config: config, defaults: Self.freshDefaults(), vault: MemoryVault(), demoSignIn: demo)
        try await app.didSignIn(AccountTests.tokens(sub: "u-own", email: "own@example.com", access: "own"))
        app.choose(Tenant(id: "t-own", name: "自分の会社", platformId: nil))
        let own = app.accountId

        await app.signInWithPublicDemo()

        #expect(app.account?.isPublicDemo == true)
        #expect(app.phase == .choosingTenant)
        let demoTenant = Tenant(id: "t-demo", name: "デモの会社", platformId: "pf-demo", slug: PublicDemoClient.tenantSlug)
        app.openPendingTenant(from: [demoTenant])
        #expect(app.phase == .ready(demoTenant))
        #expect(app.accounts.contains { $0.id == own })
    }

    // MARK: 道具

    private static func demoTokens(access: String) -> TokenSet {
        var tokens = AccountTests.tokens(sub: "u-demo", email: "demo@example.com", access: access)
        tokens.publicDemo = true
        return tokens
    }

    private static func freshDefaults() -> UserDefaults {
        let name = "DemoAccountTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }
}

private actor FakeDemo: DemoSigningIn {
    let tokens: TokenSet?
    let error: AuthError?
    private(set) var calls = 0

    init(tokens: TokenSet?, error: AuthError? = nil) {
        self.tokens = tokens
        self.error = error
    }

    func signIn() async throws -> TokenSet {
        calls += 1
        if let error { throw error }
        guard let tokens else { throw AuthError.invalidResponse }
        return tokens
    }
}
