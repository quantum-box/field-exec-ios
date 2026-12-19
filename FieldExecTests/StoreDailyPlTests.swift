import Foundation
import SwiftUI
import Testing
@testable import FieldExec

/// 本物の応答と同じ形（数字が入っていない所は null）。店名は架空。
private let sample = #"""
{"title":"店舗別 日次PL表","businessDate":"2026-12-18","generatedAt":"2026-12-19T06:13:12Z",
 "sites":[{"siteId":"s1","siteCode":"F001","siteName":"見本ラーメン 駅前店",
   "sales":{"dayBudget":370645,"daySales":null,"dayDiff":null,"mtdBudget":6671615,"mtdSales":5005550,"mtdDiff":-1666065,"pace":11083718,"lastYearMtd":null,"lastYearDiff":null,"lastYearRatioBp":null},
   "fl":{"labor":{"targetBp":2700,"actualBp":2653,"diffBp":-47,"cost":940000},"food":{"targetBp":3000,"actualBp":2963,"diffBp":-37,"cost":1050000},"liquor":{"targetBp":300,"actualBp":248,"diffBp":-52,"cost":88000},"total":{"targetBp":6000,"actualBp":5864,"diffBp":-136,"cost":2078000}},
   "profit":{"monthBudget":11490000,"pace":11083718,"budgetAchievementBp":9646,"profitTarget":2642700,"profit":2401126,"profitAchievementBp":9086,"profitRateBp":2166,"lastYearMonth":10700000,"lastYearMonthDiff":383718},
   "sources":{"dayBudget":"field"},"entered":{},"revision":0,"openDay":true,"missingSalesDays":3,
   "notes":["売上が未入力の営業日: 12/15、12/16、12/17"]}],
 "total":{"sales":{"dayBudget":2639675,"daySales":null,"mtdSales":35038860,"mtdDiff":-12475365},"fl":{"total":{"targetBp":6000,"actualBp":5989,"diffBp":-11}},"profit":{"profit":15570685,"lastYearMonthDiff":1156048}},
 "average":{},"lines":[{"label":"本部の借入・リース","amount":-1150000}],"cashFlow":14420685,"wholeCompany":true,
 "missingSalesSites":["見本ラーメン 駅前店"],"daily":[{"date":"2026-12-18","sales":null}],
 "notes":["給与を見る権限が無いため、勤怠から計算した人件費は出していません"],"excludedSources":[{"source":"payroll","reason":"permissionDenied"}]}
"""#

@MainActor
struct StoreDailyPlTests {
    private func client(_ http: FieldHTTP) -> FeatureClient {
        FeatureClient(http: http, tenant: TenantHeaders(operatorId: "op", platformId: "pf"), onSessionExpired: {})
    }

    @Test func 店ごとの3つのまとまりを読む() async throws {
        let http = StubHTTP()
        http.bodies[ReportsModel.path] = sample
        let model = StoreDailyPlModel(client: client(http), ymd: "2026-12-18")
        await model.refresh()
        guard case let .ready(report) = model.load else { Issue.record("読めなかった"); return }
        #expect(http.requests[0].query == [URLQueryItem(name: "businessDate", value: "2026-12-18")])
        #expect(report.sites.count == 1)
        let site = report.sites[0]
        #expect(site.sales?.daySales == nil)
        #expect(site.fl?.labor?.actualBp == 2653)
        #expect(site.notes == ["売上が未入力の営業日: 12/15、12/16、12/17"])
        #expect(report.total?.profit?.profit == 15_570_685)
        #expect(report.notes?.first?.hasPrefix("給与を見る権限") == true)
    }

    @Test func 入っていない数字は未入力と出す() throws {
        let report = try FieldJSON.decode(StoreDailyPl.self, from: Data(sample.utf8))
        let site = report.sites[0]
        let sales = PlFormat.figures(.sales, sales: site.sales, fl: site.fl, profit: site.profit)
        #expect(sales[0] == PlFigure(label: "当日売上", value: "未入力", lead: true))
        #expect(sales.first { $0.label == "累計差" }?.tone == .bad)
        let fl = PlFormat.figures(.fl, sales: site.sales, fl: site.fl, profit: site.profit)
        #expect(fl[0].value == "58.6%")
        // 費用の割合は、目標より低いほうが良い。
        #expect(fl.first { $0.label == "人件費の差" }?.value == "-0.5pt")
        #expect(fl.first { $0.label == "人件費の差" }?.tone == .good)
        let total = report.total!
        let profit = PlFormat.figures(.profit, sales: total.sales, fl: total.fl, profit: total.profit)
        #expect(profit.first { $0.label == "前年との差" }?.value == "+\u{FFE5}1,156,048")
        #expect(profit.first { $0.label == "利益率" }?.value == "未入力")
    }

    @Test func 店がないときは案内を出す() async {
        let http = StubHTTP()
        http.bodies[ReportsModel.path] = #"{"title":"t","businessDate":"2026-12-18","sites":[]}"#
        let model = StoreDailyPlModel(client: client(http), ymd: "2026-12-18")
        await model.refresh()
        #expect(model.load == .problem(.noStores))
    }

    @Test func 見本のレポートも表で読める() async throws {
        let http = DemoFieldHTTP()
        let model = StoreDailyPlModel(client: client(http), ymd: "2026-03-15")
        await model.refresh()
        guard case let .ready(report) = model.load else { Issue.record("読めなかった"); return }
        #expect(report.sites.count == 3)
        #expect(report.total?.sales?.daySales != nil)
    }
}

struct DemoAndPushTests {
    @Test func デモの入口のトークンを読む() throws {
        let now = Date(timeIntervalSince1970: 1_000)
        let tokens = try PublicDemoClient.decode(Data("""
        {"AuthenticationResult":{"AccessToken":"a","IdToken":"i","RefreshToken":"r","ExpiresIn":3600,"TokenType":"Bearer"}}
        """.utf8), now: now)
        #expect(tokens.isPublicDemo)
        #expect(tokens.expiresAt == now.addingTimeInterval(3600))
        #expect(throws: AuthError.invalidResponse) {
            try PublicDemoClient.decode(Data(#"{"AuthenticationResult":{"AccessToken":"","IdToken":"i","RefreshToken":"r","ExpiresIn":1,"TokenType":"Bearer"}}"#.utf8))
        }
    }

    @Test func 前の版で置いたトークンはデモではない() throws {
        let old = #"{"accessToken":"a","idToken":"i","refreshToken":"r","expiresAt":0}"#
        let tokens = try JSONDecoder().decode(TokenSet.self, from: Data(old.utf8))
        #expect(!tokens.isPublicDemo)
    }

    @Test func 会社の短い名前を読む() throws {
        let tenants = try FieldAPI.decodeTenants(Data(#"""
        [{"id":"t1","name":"見本ダイニング","slug":"demo-hidamari-dining","platformId":"p"},{"id":"t2","name":"別の会社"}]
        """#.utf8))
        #expect(tenants.first { $0.id == "t1" }?.slug == PublicDemoClient.tenantSlug)
        #expect(tenants.first { $0.id == "t2" }?.slug == nil)
    }

    @Test func 通知から開く所を読む() {
        let route = PushRoute(userInfo: ["field": ["tenantId": "tn_1", "screen": "reports", "businessDate": "2026-12-18"]])
        #expect(route == PushRoute(tenantId: "tn_1", businessDate: "2026-12-18"))
        // 日付が読めない・ほかの画面なら、会社を開くだけ。
        #expect(PushRoute(userInfo: ["field": ["tenantId": "tn_1", "screen": "reports", "businessDate": "12/18"]])?.businessDate == nil)
        #expect(PushRoute(userInfo: ["field": ["tenantId": "tn_1", "screen": "other", "businessDate": "2026-12-18"]])?.businessDate == nil)
        #expect(PushRoute(userInfo: ["aps": [:]]) == nil)
        #expect(PushCenter.path("ab12") == "/v1/field/me/mobile-app/push-devices/ab12")
    }
}
