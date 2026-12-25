import Foundation

/// ダッシュボードに置ける数字のカード。id は Web 版と同じものを使う。
enum ExecutiveCardID: String, CaseIterable, Sendable, Hashable {
    case sales
    case grossProfit = "gross-profit"
    case cashBalance = "cash-balance"
    case storeSales = "store-sales"
    case receivables
    case receivablesOverdue = "receivables-overdue"
    case payables
    case unpaidInvoices = "unpaid-invoices"
    case orders
    case newCustomers = "new-customers"
    case reservationsToday = "reservations-today"
    // お店の数字（店舗別の日次PL・日次速報から作る）
    case headline
    case storeAlerts = "store-alerts"
    case daySales = "day-sales"
    case budgetRate = "budget-rate"
    case pace
    case lastYear = "last-year"
    case customers
    case averageSpend = "average-spend"
    case salesTrend = "sales-trend"
    case storeRanking = "store-ranking"
    case laborRate = "labor-rate"
    case foodRate = "food-rate"
    case liquorRate = "liquor-rate"
    case flRate = "fl-rate"
    case storeProfit = "store-profit"
    case cashFlow = "cash-flow"

    /// 知らない id と重なりを外す。並びはそのまま。
    static func known(_ ids: [String]) -> [ExecutiveCardID] {
        var seen = Set<ExecutiveCardID>()
        return ids.compactMap(ExecutiveCardID.init(rawValue:)).filter { seen.insert($0).inserted }
    }

    var definition: ExecutiveCardDefinition { ExecutiveCardDefinition.of(self) }
}

enum ExecutiveCardKind: Sendable {
    case number
    case stores
    /// 1 つの数字と、比べた結果の一言。
    case tile
    /// 今の様子を数行の文章で。
    case headline
    /// 気をつけるお店。
    case alerts
    /// お店のランキング。
    case ranking
    /// 日ごとの売上の棒グラフ。
    case trend
}

/// ダッシュボードに並ぶ 1 枚。アプリで描けないカードも、並びのとおり場所を取る。
enum DashboardCard: Sendable, Hashable {
    case card(ExecutiveCardID)
    case table(DashboardTable)
    case workReport(DashboardWorkReport)
    case report(DashboardReport)
    case webOnly(id: String, title: String)

    var cardID: ExecutiveCardID? {
        if case let .card(id) = self { return id }
        return nil
    }

    var key: String {
        switch self {
        case .card(let id): id.rawValue
        case .table(let table): table.id
        case .workReport: "work-report"
        case .report(let report): report.id
        case .webOnly(let id, _): id
        }
    }

    var title: String {
        switch self {
        case .card(let id): id.definition.title
        case .table(let table): table.title
        case .workReport(let report): report.title
        case .report(let report): report.title
        case .webOnly(_, let title): title
        }
    }

    static func layout(_ ids: [String], tables: [DashboardTable] = [],
                       workReport: DashboardWorkReport = .standard,
                       reports: [DashboardReport] = []) -> [DashboardCard] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }.map { id in
            if let card = ExecutiveCardID(rawValue: id) { return .card(card) }
            if id == "work-report" { return .workReport(workReport) }
            if let report = reports.first(where: { $0.id == id }) { return .report(report) }
            if let table = (tables + DashboardTable.presets).first(where: { $0.id == id }) {
                if !table.columns.isEmpty { return .table(table) }
                return .webOnly(id: id, title: table.title)
            }
            return .webOnly(id: id, title: id.hasPrefix("table-") ? "店舗別の表" : "このカード")
        }
    }
}

struct DashboardColumn: Codable, Sendable, Hashable, Identifiable {
    var key: String
    var label: String
    var id: String { key }
}

struct DashboardWorkReport: Codable, Sendable, Hashable {
    var title: String
    var columns: [DashboardColumn]

    static let choices: [DashboardColumn] = [
        .init(key: "status", label: "提出状況"), .init(key: "netSales", label: "純売上（円）"),
        .init(key: "customerCount", label: "客数（人）"), .init(key: "grossSales", label: "売上総額（円）"),
        .init(key: "discount", label: "値引き（円）"), .init(key: "refund", label: "返品・返金（円）"),
        .init(key: "transactionCount", label: "取引数（件）"), .init(key: "groupCount", label: "組数（組）"),
        .init(key: "note", label: "メモ"), .init(key: "adoption", label: "営業実績への採用"),
    ]
    static let standard = Self(title: "日報", columns: Array(choices.prefix(3)))
}

struct DashboardTable: Codable, Sendable, Hashable, Identifiable {
    var id: String
    var title: String
    var columns: [DashboardColumn]
    var period = "mtd"
}

struct ExecutiveCardDefinition: Sendable, Equatable {
    var title: String
    /// いつの数字か。カードの右上に小さく出す。
    var when: String
    var kind: ExecutiveCardKind = .number
    var currency = false
    var unit: String?

    static func of(_ id: ExecutiveCardID) -> ExecutiveCardDefinition {
        switch id {
        case .sales: .init(title: "売上", when: "今月", currency: true)
        case .grossProfit: .init(title: "粗利", when: "今月", currency: true)
        case .cashBalance: .init(title: "今日の口座残高", when: "今日", currency: true)
        case .storeSales: .init(title: "店舗別の売上", when: "月初から昨日まで", kind: .stores, currency: true)
        case .receivables: .init(title: "売掛の残り", when: "いま", currency: true)
        case .receivablesOverdue: .init(title: "期限を過ぎた売掛", when: "いま", currency: true)
        case .payables: .init(title: "買掛の残り", when: "いま", currency: true)
        case .unpaidInvoices: .init(title: "未入金の請求", when: "いま", currency: true)
        case .orders: .init(title: "注文数", when: "今月", unit: "件")
        case .newCustomers: .init(title: "新規顧客数", when: "今月", unit: "名")
        case .reservationsToday: .init(title: "今日の予約", when: "今日", unit: "件")
        case .headline: .init(title: "今日の結論", when: "昨日まで", kind: .headline)
        case .storeAlerts: .init(title: "気をつけるお店", when: "昨日まで", kind: .alerts)
        case .daySales: .init(title: "1日の売上", when: "昨日", kind: .tile)
        case .budgetRate: .init(title: "予算の達成率", when: "昨日まで", kind: .tile)
        case .pace: .init(title: "月末の見込み", when: "昨日まで", kind: .tile)
        case .lastYear: .init(title: "前年比", when: "昨日まで", kind: .tile)
        case .customers: .init(title: "客数", when: "昨日まで", kind: .tile)
        case .averageSpend: .init(title: "客単価", when: "昨日まで", kind: .tile)
        case .salesTrend: .init(title: "売上の推移", when: "昨日まで", kind: .trend)
        case .storeRanking: .init(title: "お店のランキング", when: "昨日まで", kind: .ranking)
        case .laborRate: .init(title: "人件費率", when: "昨日まで", kind: .tile)
        case .foodRate: .init(title: "食材の原価率", when: "昨日まで", kind: .tile)
        case .liquorRate: .init(title: "酒の原価率", when: "昨日まで", kind: .tile)
        case .flRate: .init(title: "FL比率", when: "昨日まで", kind: .tile)
        case .storeProfit: .init(title: "売上利益の見込み", when: "昨日まで", kind: .tile)
        case .cashFlow: .init(title: "キャッシュフロー", when: "昨日まで", kind: .tile)
        }
    }
}

/// 1 つの数字。読めなかったときは理由、見る権限がないときは forbidden。
struct Metric: Sendable, Equatable {
    var value: Double?
    var error: String?
    var forbidden = false
    /// 数え切れなかった。value 件「以上」ある。
    var atLeast = false

    static func ok(_ value: Double?) -> Metric { Metric(value: value) }
    static let forbiddenMetric = Metric(value: nil, forbidden: true)

    static func failed(_ reason: Error, message: String) -> Metric {
        (reason as? FieldAPIError) == .forbidden ? .forbiddenMetric : Metric(value: nil, error: message)
    }
}

struct StoreSalesRow: Sendable, Equatable {
    var name: String
    var netSales: Double?
}

enum ExecutiveCardValue: Sendable, Equatable {
    /// note は数字の下に出す一言（粗利率など）。
    case number(Metric, note: String? = nil)
    case stores(rows: [StoreSalesRow], error: String? = nil, forbidden: Bool = false)
    /// 日次PL・日次速報から作った数字。読めなければ problem。
    case tile(Tile?, problem: CardProblem? = nil)
    /// 日次PLそのもの。結論・気をつけるお店・ランキング・推移は、これを描く。
    case report(StoreDailyPl?, problem: CardProblem? = nil)
}

/// カードの数字を出せない理由。
enum CardProblem: Sendable, Equatable {
    case forbidden
    case failed(String)

    init(_ reason: Error, message: String) {
        self = (reason as? FieldAPIError) == .forbidden ? .forbidden : .failed(message)
    }
}

typealias ExecutiveCardValues = [ExecutiveCardID: ExecutiveCardValue]
