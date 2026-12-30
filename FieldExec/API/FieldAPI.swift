import Foundation

/// 会社（テナント）。一覧から選ぶ。
struct Tenant: Codable, Sendable, Equatable, Identifiable, Hashable {
    var id: String
    var name: String
    var platformId: String?
    /// どの環境の一覧から来たか。前の版で覚えた会社には無いので nil は本番として扱う。
    var environment: TenantEnvironment?
    /// 会社の短い名前（URL に使うもの）。デモで最初に開く会社を見分けるのに使う。
    var slug: String?

    func headers(defaultPlatformId: String) -> TenantHeaders {
        TenantHeaders(operatorId: id, platformId: platformId ?? defaultPlatformId)
    }

    var isSandbox: Bool { environment == .sandbox }
}

/// 会社のいる環境。Web 版と同じく、本番と検証環境の両方から会社を集める。
enum TenantEnvironment: String, Codable, Sendable, Hashable {
    case production
    case sandbox
}

/// 会社の一覧を読みに行く先。
struct TenantListSource: Sendable, Equatable {
    var environment: TenantEnvironment
    var headers: TenantHeaders
}

/// 管理者は自分を閲覧者に含めなかった配置も直せる。数字や共有先はメニューに保持しない。
struct DashboardSummary: Decodable, Identifiable, Sendable {
    let id: String
    let name: String
}

/// 管理者が作って、この人に共有したダッシュボード。
struct ExecutiveDashboard: Sendable, Hashable, Identifiable {
    var id: String
    var name: String
    /// 並べるカード。アプリで描けないカードは「Web 版で見てください」として入っている。
    var cards: [DashboardCard]
    /// 以前の「レポート」だけが許可されているときも、共有された表は読める。
    var hasTables = false
    /// レポートの一覧に並べる日。管理者が決める。
    var reportDates: ReportDates = .daily
    /// レポートの一覧を開いたときの日。管理者が決める。
    var openOn: ReportOpenOn = .yesterday
    var siteIds: [String] = []
    var workbook: DashboardWorkbook.Reference?
}

/// レポートの一覧に並べる日。毎日か、締めた月の月末だけか。
enum ReportDates: String, Sendable, Hashable {
    case daily
    case monthEnd
}

/// ダッシュボードが最初に表示する営業日。
enum ReportOpenOn: String, Sendable, Hashable {
    case yesterday
    case lastMonthEnd
    case today

    func businessDate(now: Date) -> Date {
        switch self {
        case .today: FieldDay.calendar.startOfDay(for: now)
        case .yesterday: ReportMonth.yesterday(now)
        case .lastMonthEnd: ReportMonth.closed(now: now).monthEnd
        }
    }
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
    static let adminDashboardsPath = "/v1/erp/executive-dashboards"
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

    /// 本番と検証環境の会社をまとめて読む（Web 版と同じ）。
    /// 片方だけ読めなかったときは、読めた方を出す。全部だめなら最初の失敗を返す。
    func listTenants(from sources: [TenantListSource]) async throws -> [Tenant] {
        let results = await withTaskGroup(of: (Int, Result<[Tenant], Error>).self) { group in
            for (index, source) in sources.enumerated() {
                group.addTask {
                    do {
                        let tenants = try await listTenants(listHeaders: source.headers).map {
                            var tenant = $0
                            // 一覧に platformId が無い会社は、読みに行った環境のものを使う。
                            tenant.platformId = tenant.platformId ?? source.headers.platformId
                            tenant.environment = source.environment
                            return tenant
                        }
                        return (index, .success(tenants))
                    } catch {
                        return (index, .failure(error))
                    }
                }
            }
            var collected: [(Int, Result<[Tenant], Error>)] = []
            for await result in group { collected.append(result) }
            return collected.sorted { $0.0 < $1.0 }.map(\.1)
        }
        // サインインが切れていたら、ほかが読めても入り直してもらう。
        for case let .failure(error) in results where (error as? FieldAPIError) == .unauthorized {
            throw error
        }
        let lists = results.compactMap { try? $0.get() }
        if lists.isEmpty, case let .failure(error)? = results.first { throw error }
        var seen = Set<String>()
        return lists.joined().filter { seen.insert($0.id).inserted }
    }

    static func decodeTenants(_ data: Data) throws -> [Tenant] {
        struct Raw: Decodable {
            let id: String
            let name: String
            let platformId: String?
            let slug: String?
        }
        return try FieldJSON.decode([Raw].self, from: data)
            .filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { Tenant(id: $0.id, name: $0.name, platformId: $0.platformId?.nilIfEmpty, slug: $0.slug?.nilIfEmpty) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// 管理者が、この人のアプリに出すと決めた画面。
    func listMyFeatures(tenant: TenantHeaders) async throws -> [AppFeature] {
        struct Raw: Decodable { let features: [String] }
        let data = try await http.send(FieldRequest(path: Self.myFeaturesPath, tenant: tenant))
        return AppFeature.known(try FieldJSON.decode(Raw.self, from: data).features)
    }

    func listManagedDashboards(tenant: TenantHeaders) async throws -> [DashboardSummary] {
        struct List: Decodable { let dashboards: [DashboardSummary] }
        let data = try await http.send(FieldRequest(path: Self.adminDashboardsPath, tenant: tenant))
        return try FieldJSON.decode(List.self, from: data).dashboards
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
                let siteIds: [String]?
                let workReport: DashboardWorkReport?
                let workbook: DashboardWorkbook.Reference?
                struct Table: Decodable {
                    let columns: [DashboardColumn]?
                    let period: String?
                    let id: String
                    let title: String?
                }
                let tables: [Table]?
                let reportDates: String?
                let openOn: String?
            }
            let dashboards: [Dashboard]
            let workbookEnabled: Bool?
        }
        let reports = DashboardReport.byDashboard(data)
        let list = try FieldJSON.decode(Raw.self, from: data)
        return list.dashboards.map {
            ExecutiveDashboard(
                id: $0.id,
                name: $0.name,
                cards: DashboardCard.layout(
                    $0.cards,
                    tables: ($0.tables ?? []).map { table in
                        DashboardTable(id: table.id, title: table.title?.nilIfEmpty ?? "店舗別の表",
                                       columns: table.columns ?? [], period: table.period ?? "mtd")
                    },
                    workReport: $0.workReport ?? .standard,
                    reports: reports[$0.id] ?? []
                ),
                hasTables: !($0.tables ?? []).isEmpty,
                // 知らない値や、まだ送らない API では、いままでどおり毎日・昨日から。
                reportDates: $0.reportDates.flatMap(ReportDates.init(rawValue:)) ?? .daily,
                openOn: $0.openOn.flatMap(ReportOpenOn.init(rawValue:)) ?? .yesterday,
                siteIds: $0.siteIds ?? [],
                workbook: list.workbookEnabled == true && $0.cards.contains("work-report") ? $0.workbook : nil
            )
        }
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
