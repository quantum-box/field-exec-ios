import AuthenticationServices
import Foundation
import UIKit

/// Cognito のトークンの窓口（コードの引き換え・更新・取り消し）。
struct CognitoTokenClient: Sendable {
    let config: AppConfig
    var session: URLSession = .shared

    func exchange(code: String, verifier: String) async throws -> TokenSet {
        let response = try await post("/oauth2/token", form: [
            "grant_type": "authorization_code",
            "client_id": config.cognitoClientId,
            "code": code,
            "redirect_uri": config.redirectURI,
            "code_verifier": verifier,
        ])
        return try JSONDecoder().decode(TokenResponse.self, from: response).tokenSet(previous: nil)
    }

    func refresh(_ tokens: TokenSet) async throws -> TokenSet {
        let response = try await post("/oauth2/token", form: [
            "grant_type": "refresh_token",
            "client_id": config.cognitoClientId,
            "refresh_token": tokens.refreshToken,
        ])
        return try JSONDecoder().decode(TokenResponse.self, from: response).tokenSet(previous: tokens)
    }

    /// サインアウトのときに refresh token を使えなくする。失敗しても手元は消す。
    func revoke(_ tokens: TokenSet) async {
        _ = try? await post("/oauth2/revoke", form: [
            "client_id": config.cognitoClientId,
            "token": tokens.refreshToken,
        ])
    }

    private func post(_ path: String, form: [String: String]) async throws -> Data {
        guard let url = config.cognitoURL(path) else { throw AuthError.notConfigured }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formBody(form)
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw AuthError.network
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status >= 500 { throw AuthError.network }
        guard (200..<300).contains(status) else {
            // 応答の中身は出さず、エラーの種類だけを持つ。
            let code = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw AuthError.rejected(code ?? "HTTP_\(status)")
        }
        return data
    }

    static func formBody(_ form: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return form.sorted { $0.key < $1.key }
            .map { key, value in
                "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)"
            }
            .joined(separator: "&")
            .data(using: .utf8) ?? Data()
    }
}

/// マネージドログインを ASWebAuthenticationSession で開き、認可コードを受け取る。
@MainActor
final class WebSignIn: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var current: ASWebAuthenticationSession?

    /// fresh を true にすると、ブラウザに残ったサインインを使わずに、メールアドレスから入れ直してもらう。
    /// アカウントを足すときに使う（そのままだと、いまの人でまた入ってしまう）。
    func signIn(config: AppConfig, fresh: Bool = false) async throws -> TokenSet {
        let pkce = PKCE.make()
        let state = PKCE.randomURLSafe(byteCount: 16)
        guard config.isComplete,
              let url = config.authorizeURL(state: state, codeChallenge: pkce.challenge)
        else { throw AuthError.notConfigured }

        let callback = try await open(url: url, scheme: config.cognitoRedirectScheme, ephemeral: fresh)
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func item(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard item("state") == state else { throw AuthError.stateMismatch }
        if let error = item("error") { throw AuthError.rejected(error) }
        guard let code = item("code") else { throw AuthError.invalidResponse }
        return try await CognitoTokenClient(config: config).exchange(code: code, verifier: pkce.verifier)
    }

    private func open(url: URL, scheme: String, ephemeral: Bool) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let handler: ASWebAuthenticationSession.CompletionHandler = { callback, error in
                if let callback {
                    continuation.resume(returning: callback)
                } else if let error = error as? ASWebAuthenticationSessionError,
                          error.code == .canceledLogin {
                    continuation.resume(throwing: AuthError.cancelled)
                } else {
                    continuation.resume(throwing: AuthError.network)
                }
            }
            let session: ASWebAuthenticationSession
            if #available(iOS 17.4, *) {
                session = ASWebAuthenticationSession(
                    url: url, callback: .customScheme(scheme), completionHandler: handler
                )
            } else {
                session = ASWebAuthenticationSession(
                    url: url, callbackURLScheme: scheme, completionHandler: handler
                )
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = ephemeral
            current = session
            if !session.start() {
                continuation.resume(throwing: AuthError.network)
            }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        return windows.first(where: \.isKeyWindow) ?? windows.first ?? ASPresentationAnchor()
    }
}

