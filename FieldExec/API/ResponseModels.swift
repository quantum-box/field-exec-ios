import Foundation

// 数字を読む API の応答のうち、カードに使う所だけ。
// キーは FieldJSON.decoder() が snake_case を camelCase に直してから読む。

struct SalesDashboardResponse: Decodable, Sendable {
    struct Summary: Decodable, Sendable {
        let totalSales: Double?
        let unpaidInvoiceAmount: Double?
    }
    let summary: Summary
}

struct OrdersResponse: Decodable, Sendable {
    struct Order: Decodable, Sendable {
        let id: String
        let createdAt: String
        let customerId: String?
        let customerEmail: String?
        let userId: String?
    }
    let items: [Order]
}

struct ArApSummary: Decodable, Sendable {
    let receivableOutstanding: Double?
    let receivableOverdue: Double?
    let payableOutstanding: Double?
}

struct DailyBalancesResponse: Decodable, Sendable {
    struct Day: Decodable, Sendable {
        let closingBalance: Double?
    }
    let total: [Day]?
    let totalIncomplete: Bool?
}

struct TotalResponse: Decodable, Sendable {
    let total: Double?
}

struct ProfitSummary: Decodable, Sendable {
    let grossProfit: Double?
    let grossMarginPct: Double?
    let salesTotal: Double?
}

struct DailyFlashResponse: Decodable, Sendable {
    struct Row: Decodable, Sendable {
        let kind: String
        let label: String
        let mtdNetSales: Double?
        var dayCustomerCount: Double?
        var dayAverageSpend: Double?
        var mtdCustomerCount: Double?
        var mtdCustomerCountDays: Int?
        var mtdAverageSpend: Double?
        var adoptedDays: Int?
    }
    struct Report: Decodable, Sendable {
        var currency: String?
    }
    var report: Report?
    let rows: [Row]
}
