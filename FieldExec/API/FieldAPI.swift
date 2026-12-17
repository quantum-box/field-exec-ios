import Foundation

/// 会社（テナント）。一覧から選ぶ。
struct Tenant: Codable, Sendable, Equatable, Identifiable, Hashable {
    var id: String
    var name: String
    var platformId: String?

    func headers(defaultPlatformId: String) -> TenantHeaders {
        TenantHeaders(operatorId: id, platformId: platformId ?? defaultPlatformId)
    }
}

/// 管理者が作って、この人に共有したダッシュボード。
struct ExecutiveDashboard: Sendable, Equatable, Identifiable {
    var id: String
    var name: String
    /// アプリが知っているカードだけ。知らない id は外してある。
    var cards: [ExecutiveCardID]
    /// 表があるか。表のあるダッシュボードは、レポートとして PDF・Excel にできる。
    var hasTables = false
    /// レポートの一覧に並べる日。管理者が決める。
    var reportDates: ReportDates = .daily
    /// レポートの一覧を開いたときの日。管理者が決める。
    var openOn: ReportOpenOn = .yesterday
}

/// レポートの一覧に並べる日。毎日か、締めた月の月末だけか。
enum ReportDates: String, Sendable, Hashable {
    case daily
    case monthEnd
}

/// レポートの一覧を開いたときの日。昨日のある月か、締めた前の月か。
enum ReportOpenOn: String, Sendable, Hashable {
    case yesterday
    case lastMonthEnd
}

enum FieldJSON {
    /// API は camelCase と snake_case が混ざるので、どちらも読めるようにする。
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }

    static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        do {
            return try decoder().decode(type, from: data)
        } catch {
            throw FieldAPIError.invalidResponse
        }
    }
}

struct FieldAPI: Sendable {
    let http: FieldHTTP

    static let tenantListPath = "/get_tenants"
    static let myDashboardsPath = "/v1/field/me/executive-dashboards"
    static let myFeaturesPath = "/v1/field/me/mobile-app/features"

    /// 自分が入れる会社の一覧。
    func listTenants(listHeaders: TenantHeaders) async throws -> [Tenant] {
        let data = try await http.send(FieldRequest(
            method: "POST",
            path: Self.tenantListPath,
            query: [URLQueryItem(name: "required_action", value: "field:ListTenants")],
            tenant: listHeaders
        ))
        return try Self.decodeTenants(data)
    }

    static func decodeTenants(_ data: Data) throws -> [Tenant] {
        struct Raw: Decodable {
            let id: String
            let name: String
            let platformId: String?
        }
        return try FieldJSON.decode([Raw].self, from: data)
            .filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { Tenant(id: $0.id, name: $0.name, platformId: $0.platformId?.nilIfEmpty) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// 管理者が、この人のアプリに出すと決めた画面。
    func listMyFeatures(tenant: TenantHeaders) async throws -> [AppFeature] {
        struct Raw: Decodable { let features: [String] }
        let data = try await http.send(FieldRequest(path: Self.myFeaturesPath, tenant: tenant))
        return AppFeature.known(try FieldJSON.decode(Raw.self, from: data).features)
    }

    /// 自分に共有されたダッシュボード。
    func listMyDashboards(tenant: TenantHeaders) async throws -> [ExecutiveDashboard] {
        let data = try await http.send(FieldRequest(path: Self.myDashboardsPath, tenant: tenant))
        return try Self.decodeDashboards(data)
    }

    static func decodeDashboards(_ data: Data) throws -> [ExecutiveDashboard] {
        struct Raw: Decodable {
            struct Dashboard: Decodable {
                let id: String
                let name: String
                let cards: [String]
                struct Table: Decodable { let id: String }
                let tables: [Table]?
                let reportDates: String?
                let openOn: String?
            }
            let dashboards: [Dashboard]
        }
        return try FieldJSON.decode(Raw.self, from: data).dashboards.map {
            ExecutiveDashboard(
                id: $0.id,
                name: $0.name,
                cards: ExecutiveCardID.known($0.cards),
                hasTables: !($0.tables ?? []).isEmpty,
                // 知らない値や、まだ送らない API では、いままでどおり毎日・昨日から。
                reportDates: $0.reportDates.flatMap(ReportDates.init(rawValue:)) ?? .daily,
                openOn: $0.openOn.flatMap(ReportOpenOn.init(rawValue:)) ?? .yesterday
            )
        }
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
