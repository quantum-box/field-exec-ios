import Foundation

/// サインインで受け取ったトークン。Keychain に入れて持つ。
struct TokenSet: Codable, Sendable, Equatable {
    var accessToken: String
    var idToken: String
    var refreshToken: String
    var expiresAt: Date
    /// 登録なしで試せるデモのアカウント。アプリのサインインとは別の窓口で受け取ったので、
    /// 更新はできない。切れたらデモの入口からもう一度受け取る。前の版で置いたものには無い。
    var publicDemo: Bool?

    var isPublicDemo: Bool { publicDemo == true }

    /// 切れる 1 分前から、切れたものとして扱う。
    func isExpired(at now: Date = Date()) -> Bool {
        expiresAt.addingTimeInterval(-60) <= now
    }

    /// ID トークンに書かれたメールアドレス（画面に出すだけ。検証はしない）。
    var email: String? { claim("email") }

    /// ID トークンに書かれた人の ID（Cognito の sub）。アカウントを見分けるのに使う。
    var subject: String? { claim("sub") }

    private func claim(_ name: String) -> String? {
        let parts = idToken.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var payload = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while payload.count % 4 != 0 { payload += "=" }
        guard let data = Data(base64Encoded: payload),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return object[name] as? String
    }
}

/// Cognito のトークンの窓口が返す形。
struct TokenResponse: Decodable, Sendable, Equatable {
    let accessToken: String
    let idToken: String?
    let refreshToken: String?
    let expiresIn: Int
    let tokenType: String

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case idToken = "id_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case tokenType = "token_type"
    }

    /// 前のトークンを引き継いで、新しい組を作る。更新では refresh token が返らない。
    func tokenSet(previous: TokenSet?, now: Date = Date()) throws -> TokenSet {
        guard tokenType.lowercased() == "bearer" else { throw AuthError.invalidResponse }
        guard let idToken = idToken ?? previous?.idToken,
              let refreshToken = refreshToken ?? previous?.refreshToken
        else { throw AuthError.invalidResponse }
        return TokenSet(
            accessToken: accessToken,
            idToken: idToken,
            refreshToken: refreshToken,
            expiresAt: now.addingTimeInterval(TimeInterval(expiresIn))
        )
    }
}

enum AuthError: Error, Equatable, LocalizedError {
    case notConfigured
    case cancelled
    case stateMismatch
    case rejected(String)
    case invalidResponse
    case network
    case signedOut
    /// デモの入口に人が集まっている。
    case busy

    var errorDescription: String? {
        switch self {
        case .notConfigured: "アプリの設定が足りません。"
        case .cancelled: "サインインをやめました。"
        case .stateMismatch, .invalidResponse: "サインインの応答を読めませんでした。もう一度お試しください。"
        case .rejected: "サインインできませんでした。もう一度お試しください。"
        case .network: "つながりませんでした。電波の良い所でもう一度お試しください。"
        case .signedOut: "もう一度サインインしてください。"
        case .busy: "いまデモを開く人が多いので、少し待ってからもう一度お試しください。"
        }
    }
}
