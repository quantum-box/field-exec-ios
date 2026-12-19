import Foundation
import Testing
@testable import FieldExec

// お店の数字のカード。期待する文字は、同じ JSON を Web 版の executive-insights.ts に通して出したもの。

private let tokyo: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
    return calendar
}()

/// 2026-03-15 10:00（日本時間）。お店の数字は昨日（14 日）まで。
private let now = tokyo.date(from: DateComponents(year: 2026, month: 3, day: 15, hour: 10))!
private let tenant = TenantHeaders(operatorId: "op", platformId: "pf")
private let flashPath = "/v1/erp/master-control/organization/reports/daily-flash"

/// 3 店。本店は予算割れ、駅前店は予算と FL の設定なし、空港店はこの日の売上が未入力で赤字の見込み。
let storeReportJSON = #"""
{"title":"店舗別日次PL","businessDate":"2026-03-14","wholeCompany":true,"cashFlow":-1234567,
"missingSalesSites":["空港店"],
"sites":[
 {"siteId":"s1","siteCode":"S1","siteName":"本店","openDay":true,"missingSalesDays":0,"notes":[],
  "sales":{"dayBudget":200000,"daySales":180000,"dayDiff":-20000,"mtdBudget":2800000,"mtdSales":2650000,"mtdDiff":-150000,"pace":5870000,"lastYearMtd":2500000,"lastYearDiff":150000,"lastYearRatioBp":10600},
  "fl":{"labor":{"targetBp":2800,"actualBp":2950,"diffBp":150,"cost":781750},"food":{"targetBp":3000,"actualBp":2980,"diffBp":-20,"cost":789700},"liquor":{"targetBp":null,"actualBp":null,"diffBp":null,"cost":null},"total":{"targetBp":5800,"actualBp":5930,"diffBp":130,"cost":1571450}},
  "profit":{"monthBudget":6200000,"pace":5870000,"budgetAchievementBp":9468,"profitTarget":1300000,"profit":1100000,"profitAchievementBp":8462,"profitRateBp":1874,"lastYearMonth":5600000,"lastYearMonthDiff":270000}},
 {"siteId":"s2","siteCode":"S2","siteName":"駅前店","openDay":true,"missingSalesDays":0,"notes":[],
  "sales":{"dayBudget":null,"daySales":120000,"dayDiff":null,"mtdBudget":null,"mtdSales":1500000,"mtdDiff":null,"pace":3320000,"lastYearMtd":null,"lastYearDiff":null,"lastYearRatioBp":null},
  "fl":{"labor":{"targetBp":null,"actualBp":2500,"diffBp":null,"cost":375000},"food":{"targetBp":null,"actualBp":3100,"diffBp":null,"cost":465000},"liquor":{"targetBp":null,"actualBp":null,"diffBp":null,"cost":null},"total":{"targetBp":null,"actualBp":5600,"diffBp":null,"cost":840000}},
  "profit":{"monthBudget":null,"pace":3320000,"budgetAchievementBp":null,"profitTarget":null,"profit":700000,"profitAchievementBp":null,"profitRateBp":2108,"lastYearMonth":null,"lastYearMonthDiff":null}},
 {"siteId":"s3","siteCode":"S3","siteName":"空港店","openDay":true,"missingSalesDays":2,"notes":[],
  "sales":{"dayBudget":150000,"daySales":null,"dayDiff":null,"mtdBudget":2100000,"mtdSales":1200000,"mtdDiff":-900000,"pace":2650000,"lastYearMtd":1300000,"lastYearDiff":-100000,"lastYearRatioBp":9231},
  "fl":{"labor":{"targetBp":2800,"actualBp":3600,"diffBp":800,"cost":432000},"food":{"targetBp":3000,"actualBp":3300,"diffBp":300,"cost":396000},"liquor":{"targetBp":null,"actualBp":null,"diffBp":null,"cost":null},"total":{"targetBp":5800,"actualBp":6900,"diffBp":1100,"cost":828000}},
  "profit":{"monthBudget":4650000,"pace":2650000,"budgetAchievementBp":5699,"profitTarget":900000,"profit":-250000,"profitAchievementBp":-2778,"profitRateBp":-943,"lastYearMonth":2900000,"lastYearMonthDiff":-250000}}
],
"total":{
 "sales":{"dayBudget":350000,"daySales":300000,"dayDiff":-20000,"mtdBudget":4900000,"mtdSales":5350000,"mtdDiff":-1050000,"pace":11840000,"lastYearMtd":3800000,"lastYearDiff":50000,"lastYearRatioBp":10132},
 "fl":{"labor":{"targetBp":2800,"actualBp":2967,"diffBp":167,"cost":1588750},"food":{"targetBp":3000,"actualBp":3086,"diffBp":86,"cost":1650700},"liquor":{"targetBp":null,"actualBp":null,"diffBp":null,"cost":null},"total":{"targetBp":5800,"actualBp":6053,"diffBp":253,"cost":3239450}},
 "profit":{"monthBudget":10850000,"pace":11840000,"budgetAchievementBp":7869,"profitTarget":2200000,"profit":1550000,"profitAchievementBp":7045,"profitRateBp":1309,"lastYearMonth":8500000,"lastYearMonthDiff":20000}},
"daily":[{"date":"2026-03-13","sales":310000,"budget":350000,"missingSites":0,"missingBudgetSites":1},{"date":"2026-03-14","sales":300000,"budget":350000,"missingSites":1,"missingBudgetSites":1}],
"notes":[]}
"""#

private let weekAgoJSON = #"""
{"title":"","businessDate":"2026-03-07","sites":[{"siteId":"s1","siteName":"本店","sales":{"daySales":160000}},{"siteId":"s2","siteName":"駅前店","sales":{"daySales":null}},{"siteId":"s3","siteName":"空港店","sales":{"daySales":140000}}]}
"""#

private let flashJSON = #"""
{"report":{"currency":"JPY"},"rows":[
{"kind":"site","label":"本店","mtdNetSales":2650000,"dayCustomerCount":60,"dayAverageSpend":3000,"mtdCustomerCount":880,"mtdCustomerCountDays":14,"mtdAverageSpend":3011,"adoptedDays":14},
{"kind":"site","label":"駅前店","mtdNetSales":1500000,"dayCustomerCount":null,"dayAverageSpend":null,"mtdCustomerCount":null,"mtdCustomerCountDays":0,"mtdAverageSpend":null,"adoptedDays":14},
{"kind":"total","label":"合計","mtdNetSales":4150000,"dayCustomerCount":60,"dayAverageSpend":3000,"mtdCustomerCount":880,"mtdCustomerCountDays":14,"mtdAverageSpend":3011,"adoptedDays":14}]}
"""#

private func report() throws -> StoreDailyPl {
    try FieldJSON.decode(StoreDailyPl.self, from: Data(storeReportJSON.utf8))
}

private func weekAgo() throws -> StoreDailyPl {
    try FieldJSON.decode(StoreDailyPl.self, from: Data(weekAgoJSON.utf8))
}

/// 日次PLを、日付ごとに違う JSON で返す。
private final class ReportHTTP: FieldHTTP, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [FieldRequest] = []
    var failure: FieldAPIError?
    var requests: [FieldRequest] { lock.withLock { _requests } }

    func send(_ request: FieldRequest) async throws -> Data {
        try lock.withLock {
            _requests.append(request)
            if let failure { throw failure }
            if request.path == flashPath { return Data(flashJSON.utf8) }
            guard request.path == ReportsModel.path else { throw FieldAPIError.http(404) }
            let date = request.query.first { $0.name == "businessDate" }?.value
            return Data((date == "2026-03-07" ? weekAgoJSON : storeReportJSON).utf8)
        }
    }
}

struct StoreCardTests {
    @Test func お店の数字のダッシュボードのカードをすべて知っている() {
        let ids = ["headline", "day-sales", "budget-rate", "pace", "last-year", "fl-rate",
                   "store-profit", "sales-trend", "store-alerts", "store-ranking"]
        #expect(DashboardCard.layout(ids).allSatisfy { $0.cardID != nil })
    }

    @Test func 描けないカードは場所を取ってWeb版で見てもらう() throws {
        let json = """
        {"dashboards":[{"id":"d1","name":"お店","cards":["headline","store-pl","table-abc","table-x","next-year-card"],
          "tables":[{"id":"table-abc","title":"店長会の表","columns":[]}]}]}
        """
        let cards = try FieldAPI.decodeDashboards(Data(json.utf8))[0].cards
        #expect(cards == [
            .card(.headline),
            .webOnly(id: "store-pl", title: "店舗別の日次PL"),
            .webOnly(id: "table-abc", title: "店長会の表"),
            .webOnly(id: "table-x", title: "店舗別の表"),
            .webOnly(id: "next-year-card", title: "このカード"),
        ])
    }

    @Test func 日次PLは昨日の分をダッシュボードのお店で1回だけ読み先週の同じ曜日とも比べる() async throws {
        let http = ReportHTTP()
        let ids: [ExecutiveCardID] = [.headline, .daySales, .budgetRate, .pace, .lastYear, .flRate,
                                      .storeProfit, .salesTrend, .storeAlerts, .storeRanking]
        let values = await ExecutiveCardLoader(http: http, tenant: tenant, calendar: tokyo)
            .load(ids, now: now, dashboardId: "dash-1")
        let queries = http.requests.map { request in
            Dictionary(uniqueKeysWithValues: request.query.map { ($0.name, $0.value ?? "") })
        }
        #expect(http.requests.allSatisfy { $0.path == ReportsModel.path && $0.tenant == tenant })
        #expect(Set(queries) == [
            ["businessDate": "2026-03-14", "dashboardId": "dash-1"],
            ["businessDate": "2026-03-07", "dashboardId": "dash-1"],
        ])
        let report = try report()
        #expect(values[.headline] == .report(report))
        #expect(values[.storeRanking] == .report(report))
        #expect(values[.budgetRate] == .tile(Tile(
            value: "78.6%", note: "予算との差 -105万円", bad: true,
            coverage: "3 店のうち 2 店の数字・1 店で前の日の売上が未入力"
        )))
        #expect(values[.daySales] == .tile(Tile(
            value: "30万円", note: "予算との差 -2万円", bad: true,
            coverage: "差は 1 店で比較・先週の同じ曜日より +12.5%・先週と 1 店で比較・1 店が未入力"
        )))
    }

    @Test func 日次PLを見る権限がなければどのカードもそう出す() async {
        let http = ReportHTTP()
        http.failure = .forbidden
        let values = await ExecutiveCardLoader(http: http, tenant: tenant, calendar: tokyo)
            .load([.headline, .flRate], now: now)
        #expect(values[.headline] == .report(nil, problem: .forbidden))
        #expect(values[.flRate] == .tile(nil, problem: .forbidden))
    }

    @Test func 日次PLを読めなければ理由を出す() async {
        let http = ReportHTTP()
        http.failure = .http(500)
        let values = await ExecutiveCardLoader(http: http, tenant: tenant, calendar: tokyo)
            .load([.pace], now: now)
        #expect(values[.pace] == .tile(nil, problem: .failed("店舗別の日次PLを読めませんでした")))
    }

    @Test func 数字のカードはWeb版と同じ文字になる() throws {
        let report = try report()
        let weekAgo = try weekAgo()
        func tile(_ id: ExecutiveCardID) -> Tile? { StoreInsights.tile(id, report: report, weekAgo: weekAgo) }
        #expect(tile(.pace) == Tile(value: "1,184万円", note: "月の予算の 78.7%", bad: true, coverage: "予算と 2 店で比較"))
        #expect(tile(.lastYear) == Tile(value: "101.3%", note: "前年との差 +5万円", bad: false, coverage: "3 店のうち 2 店の数字"))
        #expect(tile(.laborRate) == Tile(value: "29.7%", note: "設定との差 +1.7pt", bad: true, coverage: "差は 2 店で比較"))
        #expect(tile(.foodRate) == Tile(value: "30.9%", note: "設定との差 +0.9pt", bad: true, coverage: "差は 2 店で比較"))
        #expect(tile(.liquorRate) == Tile(value: "—", note: nil, bad: false, coverage: "まだ計算できるお店がありません"))
        #expect(tile(.flRate) == Tile(value: "60.5%", note: "設定との差 +2.5pt", bad: true, coverage: "差は 2 店で比較"))
        #expect(tile(.storeProfit) == Tile(value: "155万円", note: "目標の 70.5%", bad: true, coverage: "目標と 2 店で比較"))
        #expect(tile(.cashFlow) == Tile(value: "-123万円", note: nil, bad: true, coverage: nil))
    }

    @Test func 客数と客単価は日次速報の合計の行から出す() async {
        let http = ReportHTTP()
        let values = await ExecutiveCardLoader(http: http, tenant: tenant, calendar: tokyo)
            .load([.customers, .averageSpend, .storeSales], now: now)
        #expect(http.requests.count == 1)
        #expect(values[.customers] == .tile(Tile(value: "880人", note: "この日 60人", coverage: "2 店のうち 1 店の数字")))
        #expect(values[.averageSpend] == .tile(Tile(value: "3,011円", note: "この日 3,000円", coverage: "2 店のうち 1 店の数字")))
    }

    @Test func 今日の結論はWeb版と同じ文章になる() throws {
        let headline = StoreInsights.headline(try report())
        #expect(headline.verdict == "売上は予算を下回っています")
        #expect(headline.bad)
        #expect(headline.lines == [
            "3月の累計は 535万円。予算より 105万円 少ないです（達成率 78.6%）。",
            "予算と比べたのは、3 店のうち 2 店です。",
            "このペースなら月末は 1,184万円、月の予算の 78.7%（2 店で比較） です。",
            "前年の同じ時期の 101.3%（2 店で比較） です。",
            "FL比率は 60.5% で、設定より 2.5pt 高いです。",
            "FL比率を設定と比べたのは、3 店のうち 2 店です。",
            "1 店の売上がまだ入っていないので、数字は途中です。",
            "1 店は、前の日までに売上が入っていない日があるので、累計は実際より少なく出ています。",
        ])
    }

    @Test func 売上がまだなければ結論の代わりに入れてもらう() throws {
        var report = try report()
        report.total?.sales?.mtdSales = nil
        let headline = StoreInsights.headline(report)
        #expect(headline.verdict == "3月の売上はまだ入っていません")
        #expect(headline.lines == ["お店の売上を入れると、ここに結論が出ます。"])
    }

    @Test func 気をつけるお店は理由の多い順() throws {
        let report = try report()
        let alerts = StoreInsights.alerts(report)
        #expect(alerts.map(\.site.siteName) == ["空港店", "本店"])
        #expect(alerts[0].reasons == [
            "予算より 90万円 少ない（達成率 57.1%）",
            "FL比率が設定より 11.0pt 高い",
            "このペースだと 25万円 の赤字の見込み",
            "この日の売上が未入力",
            "前の日までの売上が 2 日分未入力",
        ])
        #expect(alerts[1].reasons == ["予算より 15万円 少ない（達成率 94.6%）", "FL比率が設定より 1.3pt 高い"])
        #expect(StoreInsights.canJudgeStores(report))
        #expect(StoreInsights.partlyJudgedStores(report) == 1)
    }

    @Test func ランキングは並べ方ごとに値のないお店を最後に置く() throws {
        let sites = try report().sites
        #expect(StoreRanking.sales.sorted(sites).map(\.siteName) == ["本店", "駅前店", "空港店"])
        #expect(StoreRanking.diff.sorted(sites).map(\.siteName) == ["空港店", "本店", "駅前店"])
        #expect(StoreRanking.lastYear.sorted(sites).map(\.siteName) == ["空港店", "本店", "駅前店"])
        #expect(StoreRanking.fl.sorted(sites).map(\.siteName) == ["空港店", "本店", "駅前店"])
        #expect(StoreRanking.profit.sorted(sites).map(\.siteName) == ["空港店", "駅前店", "本店"])
        #expect(StoreRanking.diff.value(sites[2]) == "-900,000円")
        #expect(StoreRanking.diff.value(sites[1]) == "—")
        #expect(StoreRanking.fl.note(sites[0]) == "設定との差 +1.3pt")
    }

    @Test func 金額と率の見せ方() {
        #expect(InsightFormat.yenShort(9_999) == "9,999円")
        #expect(InsightFormat.yenShort(28_410_000) == "2,841万円")
        #expect(InsightFormat.yenShort(123_456_789) == "1.23億円")
        #expect(InsightFormat.yenShort(15_000, signed: true) == "+2万円")
        #expect(InsightFormat.yenShort(nil) == "—")
        #expect(InsightFormat.rate(2_850) == "28.5%")
        #expect(InsightFormat.points(-4) == "0.0pt")
        #expect(InsightFormat.points(-125) == "-1.3pt")
        #expect(InsightFormat.signedYen(0) == "0円")
    }
}
