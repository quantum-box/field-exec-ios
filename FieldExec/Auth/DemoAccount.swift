import Foundation

/// だれでも入れるデモのアカウント（Web 版の「デモアカウントでサインイン」と同じもの）。
/// パスワードは端末に持たない。Field の API に頼んで、Cognito のトークンを受け取る。
/// このアカウントはデモの会社にだけ入っている。
enum DemoAccount {
    static let loginPath = "/v1/public/demo/login"

    /// デモで最初に開く会社（ひだまりダイニング：多店舗の飲食店）。一覧になければ会社を選んでもらう。
    static let firstTenantId = "tn_01m9j96p2dcsayspcwa29k8y9b"
}

/// デモのアカウントでサインインする窓口。テストでは決まったトークンを返すものに替える。
protocol DemoSigningIn: Sendable {
    func signIn() async throws -> TokenSet
}

/// 本物の窓口。トークンが切れたときも、ここからもらい直す
/// （受け取る refresh token は Web 版のアプリクライアントのもので、このアプリでは更新に使えない）。
struct DemoSignInClient: DemoSigningIn {
    let baseURL: URL
    var session: URLSession = .shared

    func signIn() async throws -> TokenSet {
        var request = URLRequest(
            url: baseURL.appendingPathComponent(DemoAccount.loginPath), timeoutInterval: 10
        )
        request.httpMethod = "POST"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw AuthError.network
        }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200..<300: return try Self.decode(data)
        case 429: throw AuthError.busy
        default: throw AuthError.network
        }
    }

    static func decode(_ data: Data, now: Date = Date()) throws -> TokenSet {
        guard let result = try? JSONDecoder().decode(DemoLoginResponse.self, from: data).result,
              result.tokenType.lowercased() == "bearer"
        else { throw AuthError.invalidResponse }
        var tokens = TokenSet(
            accessToken: result.accessToken,
            idToken: result.idToken,
            refreshToken: result.refreshToken,
            expiresAt: now.addingTimeInterval(TimeInterval(result.expiresIn))
        )
        tokens.isPublicDemo = true
        return tokens
    }
}

/// API が返す形（Cognito の InitiateAuth と同じ書き方）。
private struct DemoLoginResponse: Decodable {
    let result: Result

    struct Result: Decodable {
        let accessToken: String
        let idToken: String
        let refreshToken: String
        let expiresIn: Int
        let tokenType: String

        enum CodingKeys: String, CodingKey {
            case accessToken = "AccessToken"
            case idToken = "IdToken"
            case refreshToken = "RefreshToken"
            case expiresIn = "ExpiresIn"
            case tokenType = "TokenType"
        }
    }

    enum CodingKeys: String, CodingKey {
        case result = "AuthenticationResult"
    }
}
