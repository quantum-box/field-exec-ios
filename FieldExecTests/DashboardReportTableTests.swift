import Foundation
import Testing
@testable import FieldExec

private let company = TenantHeaders(operatorId: "company", platformId: "platform")
private let run = "/v1/erp/dashboard-reports/storeDays"
private let definition = #"""
{"id":"report-days","title":"店舗の日ごと","source":"storeDays","range":"monthToDate",
 "rows":[{"field":"site","subtotal":false,"every":false}],
 "columns":[{"key":"sales","label":"売上","op":"sum","field":"sales"},
            {"key":"rate","label":"達成率","op":"divide","of":["sales","budget"],"hidden":false}],
 "limit":20}
"""#
private let layout = #"""
{"dashboards":[{"id":"d1","name":"店舗の表","cards":["report-days"],"tables":[],"viewerUserIds":["me"],
  "openOn":"today","reports":[\#(definition)]}]}
"""#
private let result = #"""
{"title":"店舗の日ごと","when":"2026年4月1日まで","records":2,"hiddenRows":1,"screen":"/reports/store-daily-pl","notes":[],
 "columns":[{"label":"店舗","numeric":false},{"label":"売上","numeric":true},{"label":"達成率","numeric":true}],
 "rows":[{"kind":"row","cells":[{"kind":"text","text":"本店"},{"kind":"amount","value":null},{"kind":"rate","bp":null}]},
         {"kind":"total","cells":[{"kind":"text","text":"合計"},{"kind":"amount","value":12345},{"kind":"rate","bp":9850}]}]}
"""#

struct DashboardReportTableTests {
    private func dashboard() throws -> ExecutiveDashboard {
        try #require(try FieldAPI.decodeDashboards(Data(layout.utf8)).first)
    }

    private func read(_ http: StubHTTP) async throws -> DashboardSnapshot {
        let date = try #require(FieldDay.date(ymd: "2026-04-01"))
        return await DashboardSnapshot.read(try dashboard(), day: date, http: http, tenant: company)
    }

    @Test func 集計表は設定を変えずに送り返して表と書き出しに出す() async throws {
        #expect(try dashboard().cards.map(\.key) == ["report-days"])
        #expect(try dashboard().cards.map(\.title) == ["店舗の日ごと"])
        let http = StubHTTP()
        http.bodies[run] = result
        let snapshot = try await read(http)
        #expect(http.requests.map(\.path) == [run])
        #expect(http.requests[0].method == "POST")
        let body = try JSONDecoder().decode(JSONValue.self, from: try #require(http.requests[0].body))
        let sent = try JSONDecoder().decode(JSONValue.self, from: Data(definition.utf8))
        #expect(body == .object(["businessDate": .string("2026-04-01"), "report": sent]))
        let table = try #require(snapshot.tables["report-days"])
        #expect(table.columns == ["店舗", "売上", "達成率"])
        #expect(table.lines == ["ほか 1 行あります。合計には入っています。"])
        #expect(table.rows.map(\.cells) == [
            [.text("本店"), .amount(nil), .text("—")],
            [.text("合計"), .amount(12345), .rate(9850)],
        ])
        #expect(table.rows.map(\.emphasis) == [false, true])
        #expect(snapshot.document(format: .xlsx).sections == [table])
    }

    @Test func 集計表を開けていない会社では理由だけを出す() async throws {
        let http = StubHTTP()
        http.failures[run] = .forbidden
        let snapshot = try await read(http)
        let table = try #require(snapshot.tables["report-days"])
        #expect(table.problem == .forbidden)
        #expect(table.rows.isEmpty)
    }
}
