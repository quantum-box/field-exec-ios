import Foundation
import Testing
@testable import FieldExec

struct DecodingTests {
    @Test func 共有されたダッシュボードを読み知らないカードはWeb版で見てもらい重なりを外す() throws {
        let json = """
        {"dashboards":[
          {"id":"d1","name":"毎朝の数字","cards":["sales","unknown-card","gross-profit","sales"],"viewerUserIds":["u1"]},
          {"id":"d2","name":"お店","cards":[],"viewerUserIds":[]}
        ]}
        """
        let dashboards = try FieldAPI.decodeDashboards(Data(json.utf8))
        #expect(dashboards.count == 2)
        #expect(dashboards[0].name == "毎朝の数字")
        #expect(dashboards[0].cards == [
            .card(.sales), .webOnly(id: "unknown-card", title: "このカード"), .card(.grossProfit),
        ])
        #expect(dashboards[1].cards.isEmpty)
    }

    @Test func 形の違う応答は読めないエラーにする() {
        #expect(throws: FieldAPIError.invalidResponse) {
            try FieldAPI.decodeDashboards(Data(#"{"items":[]}"#.utf8))
        }
    }

    @Test func 会社の一覧を名前順に読み名前のないものは外す() throws {
        let json = """
        [{"id":"b","name":"テスト商事株式会社","environment":"production"},
         {"id":"a","name":"見本食堂合同会社","environment":"sandbox","platformId":"p2"},
         {"id":"c","name":"  ","environment":"production"}]
        """
        let tenants = try FieldAPI.decodeTenants(Data(json.utf8))
        #expect(tenants.map(\.id) == ["b", "a"])
        #expect(tenants[1].headers(defaultPlatformId: "p1") == TenantHeaders(operatorId: "a", platformId: "p2"))
        #expect(tenants[0].headers(defaultPlatformId: "p1") == TenantHeaders(operatorId: "b", platformId: "p1"))
    }

    @Test func 粗利はcamelCaseでもsnake_caseでも読む() throws {
        let snake = try FieldJSON.decode(
            ProfitSummary.self,
            from: Data(#"{"gross_profit":100,"gross_margin_pct":25.5,"sales_total":400}"#.utf8)
        )
        let camel = try FieldJSON.decode(
            ProfitSummary.self,
            from: Data(#"{"grossProfit":100,"grossMarginPct":25.5,"salesTotal":400}"#.utf8)
        )
        #expect(snake.grossProfit == 100 && camel.grossProfit == 100)
        #expect(snake.grossMarginPct == 25.5 && camel.grossMarginPct == 25.5)
    }

    @Test func トークンの応答を読み更新では前のrefreshTokenを残す() throws {
        let now = Date(timeIntervalSince1970: 1_000)
        let first = try JSONDecoder().decode(TokenResponse.self, from: Data("""
        {"access_token":"a1","id_token":"i1","refresh_token":"r1","expires_in":3600,"token_type":"Bearer"}
        """.utf8)).tokenSet(previous: nil, now: now)
        #expect(first == TokenSet(accessToken: "a1", idToken: "i1", refreshToken: "r1",
                                  expiresAt: now.addingTimeInterval(3600)))

        let refreshed = try JSONDecoder().decode(TokenResponse.self, from: Data("""
        {"access_token":"a2","id_token":"i2","expires_in":3600,"token_type":"Bearer"}
        """.utf8)).tokenSet(previous: first, now: now)
        #expect(refreshed.accessToken == "a2")
        #expect(refreshed.refreshToken == "r1")
    }

    @Test func 期限の1分前から切れたものとして扱う() {
        let tokens = TokenSet(accessToken: "a", idToken: "i", refreshToken: "r",
                              expiresAt: Date(timeIntervalSince1970: 1_000))
        #expect(!tokens.isExpired(at: Date(timeIntervalSince1970: 900)))
        #expect(tokens.isExpired(at: Date(timeIntervalSince1970: 941)))
    }

    @Test func IDトークンからメールアドレスを読む() {
        // {"email":"someone@example.com"}
        let payload = PKCE.base64URL(Data(#"{"email":"someone@example.com"}"#.utf8))
        let tokens = TokenSet(accessToken: "a", idToken: "h.\(payload).s", refreshToken: "r", expiresAt: .now)
        #expect(tokens.email == "someone@example.com")
    }
}

struct AuthTests {
    @Test func PKCEはRFC7636の例と同じ値になる() {
        #expect(PKCE.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
            == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    @Test func 作る合言葉はURLに使える文字だけ() {
        let pkce = PKCE.make()
        #expect(pkce.verifier.count >= 43)
        #expect(pkce.verifier.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
    }

    @Test func サインインのURLに必要な値が入る() throws {
        let config = AppConfig(
            cognitoDomain: "auth.example.com", cognitoClientId: "client", cognitoRedirectScheme: "example-app",
            apiScheme: "https", apiHost: "api.example.com", listOperatorId: "op", platformId: "pf"
        )
        let url = try #require(config.authorizeURL(state: "s", codeChallenge: "c"))
        let items = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(url.host == "auth.example.com")
        #expect(url.path == "/oauth2/authorize")
        #expect(items["redirect_uri"] == "example-app://auth/callback")
        #expect(items["code_challenge_method"] == "S256")
        #expect(items["response_type"] == "code")
        #expect(config.apiBaseURL?.absoluteString == "https://api.example.com")
    }

    @Test func 設定が空のときは足りない名前を出す() {
        let config = AppConfig(dictionary: ["CognitoDomain": "$(COGNITO_DOMAIN)", "ApiHost": "api.example.com"])
        #expect(!config.isComplete)
        #expect(config.missingKeys.contains("COGNITO_DOMAIN"))
        #expect(!config.missingKeys.contains("FIELD_API_HOST"))
    }

    @Test func フォームの値はエスケープする() {
        let body = String(decoding: CognitoTokenClient.formBody(["b": "x y+z", "a": "1"]), as: UTF8.self)
        #expect(body == "a=1&b=x%20y%2Bz")
    }
}
