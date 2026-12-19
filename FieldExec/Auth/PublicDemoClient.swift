import Foundation

/// 登録なしで試せるデモの入口（`POST /v1/public/demo/login`）。
/// デモの会社（ひだまりダイニング）にだけ入れるアカウントのトークンを、Field の API が渡す。
/// パスワードはアプリに来ない。トークンはアプリのサインインとは別の窓口のものなので、
/// 切れたら更新ではなく、ここからもう一度受け取る。
struct PublicDemoClient: Sendable {
    static let path = "/v1/public/demo/login"
    /// デモで最初に開く会社。架空の会社で、Web 版のガイドの「デモで試す」と同じ。
    static let tenantSlug = "demo-hidamari-dining"

    let baseURL: URL
    var session: URLSession = .shared

    func signIn(now: Date = Date()) async throws -> TokenSet {
        var request = URLRequest(url: baseURL.appendingPathComponent(Self.path), timeoutInterval: 15)
        request.httpMethod = "POST"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw AuthError.network
        }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200..<300: return try Self.decode(data, now: now)
        case 429: throw AuthError.rejected("TooManyRequests")
        default: throw AuthError.network
        }
    }

    static func decode(_ data: Data, now: Date = Date()) throws -> TokenSet {
        struct Body: Decodable {
            struct Result: Decodable {
                let AccessToken: String
                let IdToken: String
                let RefreshToken: String
                let ExpiresIn: Int
                let TokenType: String
            }
            let AuthenticationResult: Result
        }
        guard let result = try? JSONDecoder().decode(Body.self, from: data).AuthenticationResult,
              result.TokenType.lowercased() == "bearer",
              !result.AccessToken.isEmpty, !result.IdToken.isEmpty
        else { throw AuthError.invalidResponse }
        return TokenSet(
            accessToken: result.AccessToken,
            idToken: result.IdToken,
            refreshToken: result.RefreshToken,
            expiresAt: now.addingTimeInterval(TimeInterval(result.ExpiresIn)),
            publicDemo: true
        )
    }
}
