import Foundation

/// 見本の API。設定がなくても画面を確かめられるように、決まった JSON を返す。
/// 会社名・店名・数字はすべて架空のもの。
struct DemoFieldHTTP: FieldHTTP {
    static let tenant = Tenant(id: "demo-tenant", name: "テスト商事株式会社", platformId: "demo-platform")
    static let headers = TenantHeaders(operatorId: "demo-tenant", platformId: "demo-platform")

    /// 見る権限がない、という見本にする所。
    var forbiddenPaths: Set<String> = ["/v1/erp/ar-ap/summary"]

    /// 見本の打刻と日報。押した結果が次に読んだときに出る。
    let store = DemoStore()

    func send(_ request: FieldRequest) async throws -> Data {
        try await Task.sleep(for: .milliseconds(300))
        if forbiddenPaths.contains(request.path) { throw FieldAPIError.forbidden }
        if let body = try await store.answer(request, now: Date()) { return body }
        if request.path == "/v1/storekit/orders" { return Self.orders(now: Date()) }
        if request.path == ReportsModel.path { return try DemoReport.answer(request.query) }
        guard let body = Self.bodies[request.path] else { throw FieldAPIError.http(404) }
        return Data(body.utf8)
    }

    /// 今月の注文の見本。42 件、お客さまは 31 名。
    static func orders(now: Date) -> Data {
        let created = ISODate.string(now)
        let items = (0..<42).map { index in
            ["id": "o\(index)", "created_at": created, "status": "paid", "customer_id": "c\(index % 31)"]
        }
        let body: [String: Any] = ["items": items, "limit": 100, "offset": 0]
        return (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
    }

    static let bodies: [String: String] = [
        FieldAPI.tenantListPath: """
        [{"id":"demo-tenant","name":"テスト商事株式会社","environment":"production","platformId":"demo-platform"},
         {"id":"demo-tenant-2","name":"見本食堂合同会社","environment":"production","platformId":"demo-platform"}]
        """,
        FieldAPI.myDashboardsPath: """
        {"dashboards":[
          {"id":"d1","name":"毎朝の数字","cards":["sales","gross-profit","cash-balance","store-sales","receivables"],"tables":[{"id":"table-1","title":"売上管理","columns":[{"key":"daySales","label":"当日売上"}]}],"viewerUserIds":[]},
          {"id":"d2","name":"お店の数字","cards":["headline","day-sales","budget-rate","pace","last-year","fl-rate","store-profit","sales-trend","store-alerts","store-ranking","store-pl"],"viewerUserIds":[]}
        ]}
        """,
        "/v1/erp/sales-dashboard": """
        {"period":"month","summary":{"totalSales":12840000,"unpaidInvoiceAmount":1520000,"invoiceSales":0,"squareSales":0,"newCustomersThisMonth":0,"unpaidInvoiceCount":3},"monthlySales":[],"pipelineRows":[],"recentTransactions":[]}
        """,
        "/v1/erp/profit-summary": """
        {"gross_profit":4620000,"gross_margin_pct":36.0,"sales_total":12840000}
        """,
        "/v1/erp/reconciliation/daily-balances": """
        {"total":[{"date":"2026-01-01","closingBalance":23180000}],"totalIncomplete":false}
        """,
        "/v1/erp/master-control/organization/reports/daily-flash": """
        {"report":{},"rows":[
          {"kind":"site","label":"駅前店","mtdNetSales":4210000},
          {"kind":"site","label":"本店","mtdNetSales":5380000},
          {"kind":"site","label":"商店街店","mtdNetSales":2140000},
          {"kind":"site","label":"空港店","mtdNetSales":null},
          {"kind":"total","label":"合計","mtdNetSales":11730000}
        ]}
        """,
    ]
}
