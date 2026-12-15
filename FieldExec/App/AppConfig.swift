import Foundation

/// サインインと API の行き先。値は Config/Config.xcconfig から Info.plist を通って入る。
/// リポジトリには値を置かない（README を見る）。
struct AppConfig: Sendable, Equatable {
    var cognitoDomain: String
    var cognitoClientId: String
    var cognitoRedirectScheme: String
    var apiScheme: String
    var apiHost: String
    var listOperatorId: String
    var platformId: String

    static let empty = AppConfig(
        cognitoDomain: "", cognitoClientId: "", cognitoRedirectScheme: "",
        apiScheme: "https", apiHost: "", listOperatorId: "", platformId: ""
    )

    /// サインインに使う範囲。Web 版と同じ。
    static let scopes = ["openid", "email", "profile", "aws.cognito.signin.user.admin"]

    static func fromBundle(_ bundle: Bundle = .main) -> AppConfig {
        let raw = bundle.object(forInfoDictionaryKey: "FieldConfig") as? [String: Any] ?? [:]
        return AppConfig(dictionary: raw)
    }

    init(
        cognitoDomain: String, cognitoClientId: String, cognitoRedirectScheme: String,
        apiScheme: String, apiHost: String, listOperatorId: String, platformId: String
    ) {
        self.cognitoDomain = cognitoDomain
        self.cognitoClientId = cognitoClientId
        self.cognitoRedirectScheme = cognitoRedirectScheme
        self.apiScheme = apiScheme
        self.apiHost = apiHost
        self.listOperatorId = listOperatorId
        self.platformId = platformId
    }

    init(dictionary raw: [String: Any]) {
        func value(_ key: String) -> String {
            let text = (raw[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            // 値を入れずにビルドすると "$(NAME)" が残ることがあるので、空として扱う。
            return text.hasPrefix("$(") ? "" : text
        }
        let scheme = value("ApiScheme")
        self.init(
            cognitoDomain: value("CognitoDomain"),
            cognitoClientId: value("CognitoClientId"),
            cognitoRedirectScheme: value("CognitoRedirectScheme"),
            apiScheme: scheme.isEmpty ? "https" : scheme,
            apiHost: value("ApiHost"),
            listOperatorId: value("ListOperatorId"),
            platformId: value("PlatformId")
        )
    }

    /// 足りない設定の名前。空ならそろっている。
    var missingKeys: [String] {
        [
            ("COGNITO_DOMAIN", cognitoDomain),
            ("COGNITO_CLIENT_ID", cognitoClientId),
            ("COGNITO_REDIRECT_SCHEME", cognitoRedirectScheme),
            ("FIELD_API_HOST", apiHost),
            ("FIELD_LIST_OPERATOR_ID", listOperatorId),
            ("FIELD_PLATFORM_ID", platformId),
        ].filter { $0.1.isEmpty }.map(\.0)
    }

    var isComplete: Bool { missingKeys.isEmpty }

    var redirectURI: String { "\(cognitoRedirectScheme)://auth/callback" }

    var apiBaseURL: URL? { URL(string: "\(apiScheme)://\(apiHost)") }

    func cognitoURL(_ path: String) -> URL? {
        URL(string: "https://\(cognitoDomain)\(path)")
    }

    /// マネージドログインを開く URL（認可コード + PKCE）。
    func authorizeURL(state: String, codeChallenge: String) -> URL? {
        guard var components = cognitoURL("/oauth2/authorize").flatMap({
            URLComponents(url: $0, resolvingAgainstBaseURL: false)
        }) else { return nil }
        components.queryItems = [
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "client_id", value: cognitoClientId),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "scope", value: Self.scopes.joined(separator: " ")),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "lang", value: "ja"),
        ]
        return components.url
    }
}
