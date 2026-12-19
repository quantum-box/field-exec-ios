import Foundation
import Testing
@testable import FieldExec

/// だれでも入れるデモのアカウントで入り、デモの会社を開く。
@MainActor
struct DemoAccountTests {
    private let config = AppConfig(
        cognitoDomain: "auth.example.com", cognitoClientId: "client", cognitoRedirectScheme: "fieldexec",
        apiScheme: "https", apiHost: "api.example.com", listOperatorId: "op", platformId: "pf"
    )

    @Test func APIが返すトークンを読みデモの印を付ける() throws {
        let json = """
        {"AuthenticationResult":{"AccessToken":"a","ExpiresIn":3600,"IdToken":"i","RefreshToken":"r","TokenType":"Bearer"}}
        """
        let now = Date(timeIntervalSince1970: 1_000)
        let tokens = try DemoSignInClient.decode(Data(json.utf8), now: now)
        #expect(tokens.accessToken == "a")
        #expect(tokens.idToken == "i")
        #expect(tokens.expiresAt == now.addingTimeInterval(3600))
        #expect(tokens.isPublicDemo == true)
        #expect(throws: AuthError.invalidResponse) { try DemoSignInClient.decode(Data("{}".utf8)) }
    }

    @Test func 前の版で入れたトークンはふつうのアカウントとして読む() throws {
        let old = #"{"accessToken":"a","idToken":"i","refreshToken":"r","expiresAt":0}"#
        let tokens = try JSONDecoder().decode(TokenSet.self, from: Data(old.utf8))
        #expect(tokens.isPublicDemo == nil)
    }

    @Test func デモで入るとデモの会社を開く() async {
        let demo = FakeDemo(tokens: Self.demoTokens(access: "first"))
        let app = AppModel(config: config, defaults: Self.freshDefaults(), vault: MemoryVault(), demoSignIn: demo)
        await app.bootstrap()

        await app.signInDemoAccount()

        #expect(app.account?.isPublicDemo == true)
        #expect(app.phase == .choosingTenant)
        let hidamari = Tenant(id: DemoAccount.firstTenantId, name: "ひだまりダイニング", platformId: "pf-demo")
        app.didLoadTenants([Tenant(id: "t-other", name: "ほかの会社", platformId: nil), hidamari])
        #expect(app.phase == .ready(hidamari))

        // 自分で「会社を替える」を押したときは、デモの会社に戻さない。
        app.switchTenant()
        app.didLoadTenants([hidamari])
        #expect(app.phase == .choosingTenant)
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

    // MARK: 道具

    private static func demoTokens(access: String) -> TokenSet {
        var tokens = AccountTests.tokens(sub: "u-demo", email: "demo@example.com", access: access)
        tokens.isPublicDemo = true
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
