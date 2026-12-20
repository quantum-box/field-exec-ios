import Foundation
import Testing
@testable import FieldExec

@MainActor
struct DashboardTemplateTests {
    private let tenant = TenantHeaders(operatorId: "scope", platformId: "platform")

    @Test func ひな形は本人の会社で読み取り選んだ表だけを未保存の設定に加える() async throws {
        let http = StubHTTP()
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        let bytes = Data("%PDF-1.4\n%%EOF".utf8)
        try bytes.write(to: file)
        http.bodies[DashboardTemplate.path] = #"""
        {"name":"夜の報告","cards":["table-1","sales","future"],"tables":[
          {"id":"table-1","title":"営業成績","period":"day","columns":[
            {"key":"dayBudget","label":"目標"},{"key":"daySales","label":"売上"}]}],
         "unsupported":["明日の予約数"]}
        """#
        let client = FeatureClient(http: http, tenant: tenant, onSessionExpired: {})
        let result = try await DashboardTemplate.read(file, client: client)
        #expect(http.requests.count == 1)
        let request = try #require(http.requests.first)
        #expect(request.tenant == tenant && request.method == "POST")
        #expect(request.body == bytes && request.contentType == "application/octet-stream")
        #expect(request.timeout == 120)
        #expect(result.unsupported == ["明日の予約数"])
        #expect(result.suggestions.map(\.key) == ["table-1", "sales"])
        var draft = DashboardDraft()
        draft.viewerUserIds = ["me"]
        draft.siteIds = ["s"]
        draft.openOn = "yesterday"
        let next = result.applying(["table-1", "future"], to: draft)
        #expect(next.name == "夜の報告")
        #expect(next.openOn == "yesterday")
        #expect(next.viewerUserIds == ["me"] && next.siteIds == ["s"])
        #expect(next.workReport == draft.workReport)
        let table = try #require(next.tables.first)
        #expect(next.cards == ["work-report", table.id])
        #expect(table.id != "table-1" && table.id.hasPrefix("table-"))
        #expect(table.columns.map(\.label) == ["目標", "売上"])
        #expect(table.period == "day" && next.problem == nil)
        let again = result.applying(["table-1", "sales"], to: next)
        #expect(Set(again.cards).count == 4)
        #expect(result.applying(["sales"], to: again) == again)
        #expect(http.requests.count == 1)
    }

    @Test func 空の書類とサイズを超えた書類は送らない() async throws {
        let http = StubHTTP()
        let client = FeatureClient(http: http, tenant: tenant, onSessionExpired: {})
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".xlsx")
        defer { try? FileManager.default.removeItem(at: file) }
        for length in [0, 4_000_001] {
            try Data(repeating: 0, count: length).write(to: file)
            do {
                _ = try await DashboardTemplate.read(file, client: client)
                Issue.record("対象外のファイルを読み取りました")
            } catch DashboardTemplate.FileError.tooLarge {
                #expect(length > 4_000_000)
            } catch DashboardTemplate.FileError.unreadable {
                #expect(length == 0)
            }
        }
        #expect(http.requests.isEmpty)
    }
}
