import Foundation

/// 画面が API を読み書きするときの入り口。選んだ会社のヘッダーを付ける。
@MainActor
struct FeatureClient {
    let http: FieldHTTP
    let tenant: TenantHeaders
    let onSessionExpired: @MainActor () -> Void

    func get<T: Decodable>(_ type: T.Type, _ path: String, _ query: [(String, String)] = []) async throws -> T {
        let data = try await http.send(FieldRequest(
            path: path,
            query: query.map { URLQueryItem(name: $0.0, value: $0.1) },
            tenant: tenant
        ))
        return try FieldJSON.decode(type, from: data)
    }

    /// PDF や Excel の中身をそのまま読む。
    func file(_ path: String, _ query: [(String, String)]) async throws -> Data {
        try await http.send(FieldRequest(
            path: path,
            query: query.map { URLQueryItem(name: $0.0, value: $0.1) },
            tenant: tenant,
            accept: "*/*"
        ))
    }

    func send(_ method: String, _ path: String, body: some Encodable, accept: String = "application/json",
              showsValidationErrors: Bool = false) async throws -> Data {
        try await http.send(FieldRequest(
            method: method, path: path, tenant: tenant, body: JSONEncoder().encode(body),
            accept: accept, showsValidationErrors: showsValidationErrors
        ))
    }
}
