import Foundation
import Testing
@testable import FieldExec

/// 決まった JSON を返し、読まれた所を覚えておく API。
private final class StubHTTP: FieldHTTP, @unchecked Sendable {
    var bodies: [String: String] = [:]
    var failures: [String: FieldAPIError] = [:]
    private let lock = NSLock()
    private var _requests: [FieldRequest] = []

    var requests: [FieldRequest] { lock.withLock { _requests } }

    func send(_ request: FieldRequest) async throws -> Data {
        lock.withLock { _requests.append(request) }
        if let failure = failures[request.path] { throw failure }
        guard let body = bodies[request.path] else { throw FieldAPIError.http(404) }
        return Data(body.utf8)
    }
}

private let tokyo: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    return calendar
}()

/// 2026-03-15 10:00（日本時間）
private let now = tokyo.date(from: DateComponents(year: 2026, month: 3, day: 15, hour: 10))!
private let tenant = TenantHeaders(operatorId: "op", platformId: "pf")

private func loader(_ http: StubHTTP) -> ExecutiveCardLoader {
    ExecutiveCardLoader(http: http, tenant: tenant, calendar: tokyo)
}

struct CardLoaderTests {
    @Test func 売上と未入金は1回の読み込みから作る() async {
        let http = StubHTTP()
        http.bodies["/v1/erp/sales-dashboard"] = """
        {"summary":{"totalSales":1234567,"unpaidInvoiceAmount":5000},"monthlySales":[]}
        """
        let values = await loader(http).load([.sales, .unpaidInvoices], now: now)
        #expect(values[.sales] == .number(.ok(1_234_567)))
        #expect(values[.unpaidInvoices] == .number(.ok(5000)))
        #expect(http.requests.count == 1)
        let query = Dictionary(uniqueKeysWithValues: http.requests[0].query.map { ($0.name, $0.value ?? "") })
        #expect(query == ["date_from": "2026-03-01", "date_to": "2026-03-15"])
        #expect(http.requests[0].tenant == tenant)
    }

    @Test func 粗利には粗利率を添える() async {
        let http = StubHTTP()
        http.bodies["/v1/erp/profit-summary"] = #"{"gross_profit":300000,"gross_margin_pct":30,"sales_total":1000000}"#
        let values = await loader(http).load([.grossProfit], now: now)
        #expect(values[.grossProfit] == .number(.ok(300_000), note: "粗利率 30.0%"))
    }

    @Test func 売上がないときは粗利率を出さない() async {
        let http = StubHTTP()
        http.bodies["/v1/erp/profit-summary"] = #"{"grossProfit":0,"grossMarginPct":0,"salesTotal":0}"#
        let values = await loader(http).load([.grossProfit], now: now)
        #expect(values[.grossProfit] == .number(.ok(0), note: nil))
    }

    @Test func 店舗別は店の行だけを売上の多い順に並べ未入力は最後() async {
        let http = StubHTTP()
        http.bodies["/v1/erp/master-control/organization/reports/daily-flash"] = """
        {"rows":[
          {"kind":"site","label":"駅前店","mtdNetSales":100},
          {"kind":"site","label":"空港店","mtdNetSales":null},
          {"kind":"group_total","label":"東エリア","mtdNetSales":400},
          {"kind":"site","label":"本店","mtdNetSales":300},
          {"kind":"total","label":"合計","mtdNetSales":400}
        ]}
        """
        let values = await loader(http).load([.storeSales], now: now)
        #expect(values[.storeSales] == .stores(rows: [
            StoreSalesRow(name: "本店", netSales: 300),
            StoreSalesRow(name: "駅前店", netSales: 100),
            StoreSalesRow(name: "空港店", netSales: nil),
        ]))
        #expect(http.requests[0].query == [URLQueryItem(name: "businessDate", value: "2026-03-14")])
    }

    @Test func 見る権限がない数字は権限なしにする() async {
        let http = StubHTTP()
        http.failures["/v1/erp/ar-ap/summary"] = .forbidden
        http.failures["/v1/erp/master-control/organization/reports/daily-flash"] = .forbidden
        let values = await loader(http).load([.receivables, .payables, .storeSales], now: now)
        #expect(values[.receivables] == .number(.forbiddenMetric))
        #expect(values[.payables] == .number(.forbiddenMetric))
        #expect(values[.storeSales] == .stores(rows: [], forbidden: true))
    }

    @Test func 読めなかった数字には理由を出す() async {
        let http = StubHTTP()
        http.failures["/v1/erp/reconciliation/daily-balances"] = .http(500)
        http.failures["/v1/erp/master-control/organization/reports/daily-flash"] = .network
        let values = await loader(http).load([.cashBalance, .storeSales], now: now)
        #expect(values[.cashBalance] == .number(Metric(value: nil, error: "口座残高を読めませんでした")))
        #expect(values[.storeSales] == .stores(rows: [], error: "店舗別の売上を読めませんでした"))
    }

    @Test func 残高の分からない口座があるときは数字に注意を添える() async {
        let http = StubHTTP()
        http.bodies["/v1/erp/reconciliation/daily-balances"] = """
        {"total":[{"closingBalance":100},{"closingBalance":250}],"totalIncomplete":true}
        """
        let values = await loader(http).load([.cashBalance], now: now)
        #expect(values[.cashBalance] == .number(Metric(value: 250, error: "残高の分からない口座があります")))
    }

    @Test func 注文数と新規顧客は今月の注文から数える() async {
        let http = StubHTTP()
        http.bodies["/v1/storekit/orders"] = """
        {"items":[
          {"id":"1","created_at":"2026-03-02T01:00:00Z","status":"paid","customer_id":"c1"},
          {"id":"2","created_at":"2026-03-10T01:00:00.123Z","status":"paid","customer_id":"c1"},
          {"id":"3","created_at":"2026-03-14T23:00:00Z","status":"paid","customer_email":"x@example.com"},
          {"id":"4","created_at":"2026-02-28T10:00:00Z","status":"paid","customer_id":"c9"},
          {"id":"5","created_at":"2026-03-16T01:00:00Z","status":"paid","customer_id":"c8"}
        ],"limit":100,"offset":0}
        """
        let values = await loader(http).load([.orders, .newCustomers], now: now)
        // 3/14 23:00Z は日本時間で 3/15 08:00 なので今月に入る。3/16 は先の日付なので入らない。
        #expect(values[.orders] == .number(.ok(3)))
        #expect(values[.newCustomers] == .number(.ok(2)))
    }

    @Test func 今日の予約は確定した予約の件数() async {
        let http = StubHTTP()
        http.bodies["/v1/erp/reservations"] = #"{"items":[],"total":7}"#
        let values = await loader(http).load([.reservationsToday], now: now)
        #expect(values[.reservationsToday] == .number(.ok(7)))
        let query = Dictionary(uniqueKeysWithValues: http.requests[0].query.map { ($0.name, $0.value ?? "") })
        #expect(query["status"] == "confirmed")
        #expect(query["from"] == "2026-03-14T15:00:00.000Z")
        #expect(query["to"] == "2026-03-15T15:00:00.000Z")
    }

    @Test func 並べたカードは全部に値が入る() async {
        let values = await ExecutiveCardLoader(http: DemoFieldHTTP(), tenant: DemoFieldHTTP.headers)
            .load(ExecutiveCardID.allCases, now: now)
        #expect(Set(values.keys) == Set(ExecutiveCardID.allCases))
    }
}

struct FormatterTests {
    @Test func 金額は円で区切りを入れる() {
        #expect(Formatters.jpy(1_234_567) == "￥1,234,567")
    }

    @Test func 件数には単位と以上を付ける() {
        #expect(Formatters.metric(.ok(1200), currency: false, unit: "件") == "1,200 件")
        #expect(Formatters.metric(Metric(value: 100, atLeast: true), currency: false, unit: "件") == "100 件 以上")
        #expect(Formatters.metric(.ok(nil), currency: true, unit: nil) == "—")
    }

    @Test func 読んだ時刻はHHMM時点() {
        let date = tokyo.date(from: DateComponents(year: 2026, month: 1, day: 5, hour: 9, minute: 5))!
        #expect(Formatters.readAt(date, timeZone: TimeZone(identifier: "Asia/Tokyo")!) == "09:05 時点")
    }
}
