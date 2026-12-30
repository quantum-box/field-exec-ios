import Foundation

/// どの会社（テナント）の数字を読むか。API の x-operator-id / x-platform-id になる。
struct TenantHeaders: Sendable, Equatable, Codable {
    var operatorId: String
    var platformId: String
}

struct FieldRequest: Sendable, Equatable {
    var method = "GET"
    var path: String
    var query: [URLQueryItem] = []
    var tenant: TenantHeaders
    var body: Data?
    var accept = "application/json"
    var contentType = "application/json"
    var timeout: TimeInterval = 20
    var showsValidationErrors = false

    func checked(_ data: Data, status: Int) throws -> Data {
        switch status {
        case 200..<300: return data
        case 401: throw FieldAPIError.unauthorized
        case 403: throw FieldAPIError.forbidden
        default:
            if showsValidationErrors, [400, 409, 422].contains(status),
               let reason = try? JSONDecoder().decode(FieldValidationError.self, from: data),
               !reason.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, reason.message.count <= 500 {
                throw reason
            }
            throw FieldAPIError.http(status)
        }
    }
}

struct FieldValidationError: Error, Decodable, Equatable {
    let message: String
}

enum FieldAPIError: Error, Equatable {
    case unauthorized
    /// この人には見る権限がない。カードは「見る権限がありません」と出す。
    case forbidden
    case http(Int)
    case invalidResponse
    case network
}

/// API への出入り口。テストと見本では、決まった JSON を返すものに差し替える。
protocol FieldHTTP: Sendable {
    func send(_ request: FieldRequest) async throws -> Data
}

/// 本物の API。トークンが切れていたら 1 回だけ更新して読み直す。
/// 作ったときのアカウントで読み続ける。途中でアカウントを替えても、前の画面の読み込みが別の人で走らない。
struct LiveFieldHTTP: FieldHTTP {
    let baseURL: URL
    let sessionStore: SessionStore
    let accountId: String
    var urlSession: URLSession = .shared

    func send(_ request: FieldRequest) async throws -> Data {
        do {
            return try await attempt(request, forceRefresh: false)
        } catch FieldAPIError.unauthorized {
            return try await attempt(request, forceRefresh: true)
        }
    }

    private func attempt(_ request: FieldRequest, forceRefresh: Bool) async throws -> Data {
        let token: String
        do {
            token = try await sessionStore.accessToken(for: accountId, forceRefresh: forceRefresh)
        } catch AuthError.network {
            throw FieldAPIError.network
        } catch {
            throw FieldAPIError.unauthorized
        }
        var components = URLComponents(
            url: baseURL.appendingPathComponent(request.path), resolvingAgainstBaseURL: false
        )
        if !request.query.isEmpty { components?.queryItems = request.query }
        guard let url = components?.url else { throw FieldAPIError.invalidResponse }

        var urlRequest = URLRequest(url: url, timeoutInterval: request.timeout)
        urlRequest.httpMethod = request.method
        urlRequest.cachePolicy = .reloadIgnoringLocalCacheData
        urlRequest.setValue(request.accept, forHTTPHeaderField: "Accept")
        urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue(request.tenant.operatorId, forHTTPHeaderField: "x-operator-id")
        urlRequest.setValue(request.tenant.platformId, forHTTPHeaderField: "x-platform-id")
        if let body = request.body {
            urlRequest.httpBody = body
            urlRequest.setValue(request.contentType, forHTTPHeaderField: "Content-Type")
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: urlRequest)
        } catch {
            throw FieldAPIError.network
        }
        return try request.checked(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
    }
}
