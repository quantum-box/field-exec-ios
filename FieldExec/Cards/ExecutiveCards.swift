import Foundation

/// 社長用ダッシュボードに置ける数字のカード。id は Web 版と同じものを使う。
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
}

typealias ExecutiveCardValues = [ExecutiveCardID: ExecutiveCardValue]
