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

    func signIn(config: AppConfig) async throws -> TokenSet {
        let pkce = PKCE.make()
        let state = PKCE.randomURLSafe(byteCount: 16)
        guard config.isComplete,
              let url = config.authorizeURL(state: state, codeChallenge: pkce.challenge)
        else { throw AuthError.notConfigured }

        let callback = try await open(url: url, scheme: config.cognitoRedirectScheme)
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func item(_ name: String) -> String? { items.first { $0.name == name }?.value }
        guard item("state") == state else { throw AuthError.stateMismatch }
        if let error = item("error") { throw AuthError.rejected(error) }
        guard let code = item("code") else { throw AuthError.invalidResponse }
        return try await CognitoTokenClient(config: config).exchange(code: code, verifier: pkce.verifier)
    }

    private func open(url: URL, scheme: String) async throws -> URL {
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

/// いまのトークンを持ち、切れていたら更新する。並んで呼ばれても更新は 1 回にする。
actor SessionStore {
    private let keychain: KeychainStore
    private let client: CognitoTokenClient?
    private var tokens: TokenSet?
    private var refreshing: Task<TokenSet, Error>?

    init(config: AppConfig, keychain: KeychainStore = KeychainStore()) {
        self.keychain = keychain
        self.client = config.isComplete ? CognitoTokenClient(config: config) : nil
        self.tokens = keychain.load()
    }

    var current: TokenSet? { tokens }

    func store(_ tokens: TokenSet) {
        self.tokens = tokens
        keychain.save(tokens)
    }

    func accessToken(forceRefresh: Bool = false) async throws -> String {
        guard let tokens else { throw AuthError.signedOut }
        if !forceRefresh && !tokens.isExpired() { return tokens.accessToken }
        return try await refresh(tokens).accessToken
    }

    private func refresh(_ old: TokenSet) async throws -> TokenSet {
        if let refreshing { return try await refreshing.value }
        guard let client else { throw AuthError.notConfigured }
        let task = Task { try await client.refresh(old) }
        refreshing = task
        defer { refreshing = nil }
        do {
            let next = try await task.value
            store(next)
            return next
        } catch AuthError.rejected {
            // refresh token が使えない。もう一度サインインしてもらう。
            clear()
            throw AuthError.signedOut
        }
    }

    func signOut() async {
        if let tokens, let client { await client.revoke(tokens) }
        clear()
    }

    private func clear() {
        tokens = nil
        keychain.delete()
    }
}
