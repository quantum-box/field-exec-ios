import Foundation
import Testing
@testable import FieldExec

private let inspectPath = "/v1/erp/executive-dashboards/workbooks/inspect"
private let exportPath = "/v1/erp/executive-dashboards/workbooks/export"
private let layout = #"""
{"workbookEnabled":true,"dashboards":[
  {"id":"d1","name":"本部の日報","cards":["work-report","other-card"],"tables":[],
   "viewerUserIds":["me","owner"],"siteIds":["a","b"],"openOn":"yesterday","reportDates":"daily",
   "workbook":{"name":"店舗日報.xlsx","revision":"r1","sheets":[{"name":"日報","formulaCount":2},{"name":"控え","formulaCount":0}],
     "bindings":[{"sheet":"日報","cell":"C9","key":"grossSales","siteId":"a"}],"warnings":["画像はExcelで確認してください"]}}
]}
"""#

@MainActor
struct DashboardWorkbookTests {
    private let tenant = TenantHeaders(operatorId: "company", platformId: "platform")
    private let http = StubHTTP()
    private var client: FeatureClient { FeatureClient(http: http, tenant: tenant, onSessionExpired: {}) }

    private func editor(_ target: DashboardEditorTarget = .edit("d1"), list: String = layout) async -> DashboardEditor {
        http.bodies[FieldAPI.adminDashboardsPath] = list
        http.bodies[FieldAPI.adminDashboardsPath + "/d1"] = #"{"id":"d1"}"#
        http.bodies["/v1/field/iam/users"] = #"{"users":[{"id":"me","email":"me@example.com"}]}"#
        http.bodies["/v1/erp/work-reports/sites"] = #"{"sites":[{"id":"a","name":"本店"},{"id":"b","name":"支店"}]}"#
        let editor = DashboardEditor(target: target, client: client, email: "me@example.com")
        await editor.load()
        return editor
    }

    private func source(_ list: String = layout) throws -> ReportSource {
        let dashboards = try FieldAPI.decodeDashboards(Data(list.utf8))
        return try #require(ReportSource.list(dashboards, access: .init(cards: true)).first)
    }

    private func lastBody() throws -> [String: JSONValue] {
        try JSONDecoder().decode([String: JSONValue].self, from: try #require(http.requests.last?.body))
    }

    @Test func 見本のセルを確認し日報を追加して新規保存する() async throws {
        let editor = await editor(.new)
        #expect(editor.loaded && editor.workbookEnabled)
        editor.draft.cards = ["sales"]
        editor.draft.workReport = nil
        editor.draft.openOn = "yesterday"
        let file = try reportSample(.xlsx).base64EncodedString()
        http.bodies[inspectPath] = #"""
        {"sheets":[{"name":"日報","formulaCount":2}],"bindings":[{"sheet":"日報","cell":"C9","key":"grossSales"}],
         "warnings":[],"sampleBase64":"\#(file)"}
        """#
        var inspection = try await WorkbookDraft.inspect(.sample, client: client)
        #expect(try lastBody() == ["sample": .bool(true)])
        #expect(http.requests.last?.method == "POST" && http.requests.last?.tenant == tenant)
        #expect(editor.workbook == nil && editor.draft.cards == ["sales"])
        #expect(inspection.sheets.first?.formulaCount == 2)
        inspection.add(.customerCount)
        #expect(inspection.problem(siteIds: []) != nil)
        inspection.rows[1].binding.cell = " f9 "
        inspection.rows[1].binding.siteId = "b"
        editor.applyWorkbook(inspection)
        #expect(editor.draft.cards == ["sales", "work-report"])
        #expect(editor.draft.openOn == "today" && editor.draft.workReport == .standard)
        http.bodies[FieldAPI.adminDashboardsPath] = #"{"id":"d2"}"#
        #expect(await editor.save() == "d2")
        let body = try lastBody()
        #expect(body["viewerUserIds"] == .array([.string("me")]))
        #expect(body["workbook"] == .object([
            "name": .string("営業日報.xlsx"), "fileBase64": .string(file),
            "bindings": .array([
                .object(["sheet": .string("日報"), "cell": .string("C9"), "key": .string("grossSales")]),
                .object(["sheet": .string("日報"), "cell": .string("F9"), "key": .string("customerCount"), "siteId": .string("b")]),
            ]),
        ]))
    }

    @Test(arguments: ["yesterday", "lastMonthEnd"])
    func いつものExcelは初期表示の日付を変えずに原本を差し替える(openOn: String) async throws {
        let editor = await editor(list: layout.replacingOccurrences(of: "yesterday", with: openOn))
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".XLSX")
        defer { try? FileManager.default.removeItem(at: file) }
        let bytes = try reportSample(.xlsx)
        try bytes.write(to: file)
        http.bodies[inspectPath] = #"""
        {"sheets":[{"name":"表","formulaCount":1}],"bindings":[],"warnings":["非表示のシートがあります"]}
        """#
        var proposed = try await WorkbookDraft.inspect(.file(file), client: client)
        #expect(try lastBody() == ["fileBase64": .string(bytes.base64EncodedString())])
        #expect(proposed.warnings.count == 1)
        proposed.add(.businessDate)
        proposed.rows[0].binding.cell = "B7"
        editor.applyWorkbook(proposed)
        #expect(await editor.save() == "d1")
        #expect(http.requests.last?.method == "PUT")
        let body = try lastBody()
        #expect(body["workbook"] == .object([
            "name": .string(file.lastPathComponent), "revision": .string("r1"),
            "fileBase64": .string(bytes.base64EncodedString()),
            "bindings": .array([.object(["sheet": .string("表"), "cell": .string("B7"), "key": .string("businessDate")])]),
        ]))
        #expect(body["viewerUserIds"] == .array([.string("me"), .string("owner")]))
        #expect(body["cards"] == .array([.string("work-report"), .string("other-card")]))
        #expect(body["reports"] == nil)
        #expect(body["openOn"] == .string(openOn))

        editor.applyWorkbook(nil)
        editor.applyWorkbook(proposed)
        #expect(editor.draft.openOn == openOn)
        editor.removeCard(0)
        editor.applyWorkbook(proposed)
        #expect(editor.draft.openOn == "today")
    }

    @Test func 日報に初めてひな形を付けたときだけ今日に切り替える() async throws {
        let editor = await editor(.new)
        editor.draft.openOn = "lastMonthEnd"
        let bytes = try reportSample(.xlsx).base64EncodedString()
        http.bodies[inspectPath] = #"""
        {"sheets":[{"name":"日報","formulaCount":2}],"bindings":[{"sheet":"日報","cell":"C9","key":"grossSales"}],
         "warnings":[],"sampleBase64":"\#(bytes)"}
        """#
        let workbook = try await WorkbookDraft.inspect(.sample, client: client)
        editor.applyWorkbook(workbook)
        #expect(editor.draft.openOn == "today")
        editor.draft.openOn = "yesterday"
        editor.applyWorkbook(workbook)
        #expect(editor.draft.openOn == "yesterday")
    }

    @Test func 保存済みのひな形はセルを変えたときだけ版と設定を送る() async throws {
        let editor = await editor()
        let initial = try #require(editor.workbook)
        #expect(initial.warnings.count == 1 && initial.rows[0].binding.siteId == "a")
        editor.draft.name = "支店の営業日報"
        #expect(await editor.save() == "d1")
        #expect(try lastBody()["workbook"] == nil)
        var changed = initial
        changed.rows[0].binding.cell = "a12"
        changed.rows[0].binding.sheet = "控え"
        changed.rows[0].binding.siteId = nil
        editor.applyWorkbook(changed)
        #expect(await editor.save() == "d1")
        let body = try lastBody()
        #expect(body["openOn"] == .string("yesterday"))
        #expect(body["workbook"] == .object([
            "name": .string("店舗日報.xlsx"), "revision": .string("r1"),
            "bindings": .array([.object(["sheet": .string("控え"), "cell": .string("A12"), "key": .string("grossSales")])]),
        ]))
        http.bodies[FieldAPI.adminDashboardsPath] = layout.replacingOccurrences(of: "r1", with: "r2")
        #expect(await editor.save() == nil)
        #expect(http.requests.filter { $0.method == "PUT" }.count == 2)
    }

    @Test(arguments: [true, false])
    func ひな形または日報カードを外すときは版を指定して削除する(card: Bool) async throws {
        let editor = await editor()
        if card { editor.removeCard(0) } else { editor.applyWorkbook(nil) }
        #expect(editor.workbook == nil)
        #expect(await editor.save() == "d1")
        let body = try lastBody()
        #expect(body["workbook"] == .object(["revision": .string("r1"), "remove": .bool(true)]))
        #expect((body["workReport"] == nil) == card)
    }

    @Test func 複製では元のひな形を共有しない() async throws {
        let copy = await editor(.duplicate("d1"))
        #expect(copy.workbook == nil && copy.draft.workbook == nil)
        http.bodies[FieldAPI.adminDashboardsPath] = #"{"id":"d2"}"#
        #expect(await copy.save() == "d2")
        #expect(try lastBody()["workbook"] == nil)
    }

    @Test func 入力先の上限と重複と店舗範囲を確認する() async throws {
        let editor = await editor()
        var draft = try #require(editor.workbook)
        for address in ["", "$C$9", "A0", "A01", "A1048577", "XFE1", "AAAA3", "A1:B3", "!B2", "Ａ８", "ß7"] {
            draft.rows[0].binding.cell = address
            #expect(draft.problem(siteIds: []) != nil)
        }
        draft.rows[0].binding.cell = "XFD1048576"
        #expect(draft.problem(siteIds: []) == nil)
        draft.add(.netSales)
        draft.rows[1].binding.cell = " xfd1048576 "
        #expect(draft.problem(siteIds: []) != nil)
        draft.rows[1].binding.sheet = "控え"
        #expect(draft.problem(siteIds: []) == nil)
        editor.applyWorkbook(draft)
        editor.draft.siteIds = ["b"]
        #expect(editor.problem != nil)
        #expect(await editor.save() == nil)
        #expect(!http.requests.contains { $0.method == "PUT" })
        for _ in 0..<130 { draft.add(.customerCount) }
        #expect(draft.rows.count == 120)
    }

    @Test func 対象外のファイルはFieldに送信しない() async throws {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString + ".xlsx")
        defer { try? FileManager.default.removeItem(at: file) }
        for bytes in [Data(), Data("%PDF-".utf8), Data(repeating: 0, count: 1_048_577)] {
            try bytes.write(to: file)
            await #expect(throws: DashboardTemplate.FileError.self) {
                _ = try await WorkbookDraft.inspect(.file(file), client: client)
            }
        }
        #expect(http.requests.isEmpty)
    }

    @Test func 利用設定のない会社では既存の書き出しを変えない() async throws {
        for prefix in ["", #""workbookEnabled":false,"#] {
            let list = layout.replacingOccurrences(of: #""workbookEnabled":true,"#, with: prefix)
            let editor = await editor(list: list)
            #expect(!editor.workbookEnabled && editor.workbook == nil)
            #expect(try source(list).workbook == nil)
            #expect(await editor.save() == "d1")
            #expect(try lastBody()["workbook"] == nil)
        }
        let noReport = layout.replacingOccurrences(of: #""work-report","#, with: "")
        #expect(try source(noReport).workbook == nil)
    }

    @Test(arguments: [ReportFormat.xlsx, .pdf])
    func 今日は希望形式だけを開き履歴では選んだ日を読み直す(format: ReportFormat) async throws {
        let source = try source()
        let files = ReportFiles(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { files.clear() }
        http.bodies[FieldAPI.myDashboardsPath] = layout
        let bytes = try reportSample(format)
        http.setFile(bytes, path: exportPath)
        let now = try #require(ISODate.parse("2026-03-31T15:01:00Z"))
        let days = [source.today(now: now), ReportDay(ymd: "2026-03-27", sales: nil)]
        #expect(days[0].ymd == "2026-04-01" && source.openOn == .yesterday)
        for day in days {
            let model = ReportFileModel(client: client, day: day, source: source, files: files)
            let file: URL
            if format == .xlsx {
                await model.openExcel()
                file = try #require(model.excel)
                #expect(model.pdf == .loading)
            } else {
                await model.readPDF()
                guard case .ready(let url) = model.pdf else { Issue.record("PDFがありません"); return }
                file = url
                #expect(model.excel == nil)
            }
            #expect(try Data(contentsOf: file) == bytes)
            let request = try #require(http.requests.last)
            #expect(request.tenant == tenant && request.accept == "*/*" && request.method == "POST")
            #expect(try lastBody() == [
                "dashboardId": .string("d1"), "revision": .string("r1"),
                "businessDate": .string(day.ymd), "format": .string(format.rawValue),
                "siteIds": .array([.string("a"), .string("b")]),
            ])
        }
        #expect(http.requests.map(\.path) == [FieldAPI.myDashboardsPath, exportPath, FieldAPI.myDashboardsPath, exportPath])
    }

    @Test(arguments: [ReportFormat.pdf, .xlsx])
    func ひな形の書類から戻ると表示中の営業日だけ一度読み直す(format: ReportFormat) async throws {
        let overview = "/v1/erp/work-reports/overview"
        let now = try #require(FieldDay.date(ymd: "2026-04-02"))
        let files = ReportFiles(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { files.clear() }
        http.bodies[FieldAPI.myFeaturesPath] = #"{"features":["executive-dashboard"]}"#
        http.bodies[FieldAPI.myDashboardsPath] = layout
        http.bodies[overview] = #"""
        {"days":[{"siteId":"a","siteName":"本店","businessDate":"2026-04-01","indicator":"confirmed",
          "report":{"netSalesMinor":14900,"customerCount":20}}]}
        """#
        let features = FeaturesModel(http: http, tenant: tenant, onSessionExpired: {})
        await features.refresh()
        let dashboard = DashboardModel(client: client, features: features)
        await dashboard.read(now: now)
        let source = try #require(dashboard.selected)
        let day = ReportDay(ymd: "2026-04-01", sales: nil)
        #expect(dashboard.displayDate == day.ymd)
        #expect(dashboard.current?.tables["work-report"]?.rows.first?.cells[2] == .amount(14900))
        http.bodies[overview] = http.bodies[overview]?.replacingOccurrences(of: "14900", with: "0")

        func preview(_ day: ReportDay, valid: Bool = true) async throws {
            let file = dashboard.reportFile(day: day, source: source, files: files)
            http.setFile(valid ? try reportSample(format) : Data(), path: exportPath)
            if format == .pdf {
                await file.readPDF()
                if valid {
                    guard case .ready = file.pdf else { Issue.record("PDFを開けません"); return }
                    http.setFile(try reportSample(.xlsx), path: exportPath)
                    await file.openExcel()
                    #expect(file.excel != nil)
                } else {
                    #expect(file.pdf == .problem(.unavailableFile))
                }
            } else {
                await file.openExcel()
                #expect((file.excel != nil) == valid)
            }
        }

        try await preview(source.today(now: now))
        await dashboard.refreshAfterWorkbook(now: now)
        try await preview(day, valid: false)
        await dashboard.refreshAfterWorkbook(now: now)
        try await preview(day)
        await dashboard.read(now: now, force: false)
        #expect(http.requests.filter { $0.path == overview }.count == 1)
        #expect(dashboard.current?.tables["work-report"]?.rows.first?.cells[2] == .amount(14900))
        await dashboard.refreshAfterWorkbook(now: now)
        await dashboard.refreshAfterWorkbook(now: now)
        #expect(dashboard.current?.tables["work-report"]?.rows.first?.cells[2] == .amount(0))
        #expect(http.requests.filter { $0.path == overview }.count == 2)
        #expect(http.requests.last?.query.first?.value == day.ymd)

        try await preview(day)
        await dashboard.read(now: now)
        await dashboard.refreshAfterWorkbook(now: now)
        #expect(http.requests.filter { $0.path == overview }.count == 3)

        try await preview(day)
        http.bodies[FieldAPI.myDashboardsPath] = layout.replacingOccurrences(of: "r1", with: "r2")
        await features.refresh()
        await dashboard.refreshAfterWorkbook(now: now)
        #expect(http.requests.filter { $0.path == overview }.count == 3)
    }

    @Test func 共有の変更と権限不足では別の形式に切り替えない() async throws {
        let source = try source()
        let files = ReportFiles(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { files.clear() }
        let model = ReportFileModel(client: client, day: source.today(), source: source, files: files)
        http.bodies[FieldAPI.myDashboardsPath] = layout.replacingOccurrences(of: "r1", with: "r2")
        await model.readPDF()
        #expect(model.pdf == .problem(.changed))
        #expect(http.requests.map(\.path) == [FieldAPI.myDashboardsPath])
        http.bodies[FieldAPI.myDashboardsPath] = layout
        http.failures[exportPath] = .forbidden
        await model.openExcel()
        #expect(model.excel == nil && model.excelFailure == ReportProblem.forbidden.message)
        #expect(http.requests.last?.path == exportPath)
        #expect(!FileManager.default.fileExists(atPath: files.root.path()))
    }

    @Test func ひな形の入力エラーは該当する操作だけに表示する() async throws {
        let reason = FieldValidationError(message: "日報の C12 は数式のセルです。入力先を変更してください。")
        let data = Data(#"{"code":"BAD_REQUEST","message":"\#(reason.message)"}"#.utf8)
        let editor = await editor()
        var draft = try #require(editor.workbook)
        draft.rows[0].binding.cell = "C12"
        editor.applyWorkbook(draft)
        #expect(await editor.save() == "d1")
        let save = try #require(http.requests.last)
        #expect(throws: reason) { _ = try save.checked(data, status: 400) }
        #expect(throws: FieldAPIError.forbidden) { _ = try save.checked(data, status: 403) }
        #expect(throws: FieldAPIError.http(500)) { _ = try save.checked(data, status: 500) }
        let list = try #require(http.requests.first)
        #expect(throws: FieldAPIError.http(400)) { _ = try list.checked(data, status: 400) }
        #expect(ReportProblem(reason).message == reason.message)
    }

    @Test func 閲覧にはファイル名と版だけあればよく未知の入力項目でも一覧は読める() throws {
        let future = layout.replacingOccurrences(of: "grossSales", with: "newIndicator")
        let daily = try source(future)
        #expect(daily.workbook?.name == "店舗日報.xlsx" && daily.workbook?.revision == "r1")
        let reports = try FieldAPI.decodeDashboards(Data(future.utf8))
        let restricted = ReportSource.list(reports, access: .init(reports: true))
        #expect(restricted == [.whole])
    }

    @Test func 日報がある画面でも全カードの従来の書き出しを選べる() async throws {
        let source = try source()
        let files = ReportFiles(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { files.clear() }
        #expect(source.allCards.isAvailable(in: [source]))
        #expect(source.tableSource.workbook == nil)
        #expect(!source.allCards.isAvailable(in: [source.tableSource]))
        http.bodies[FieldAPI.myDashboardsPath] = layout
        http.bodies["/v1/erp/work-reports/overview"] = #"{"days":[]}"#
        http.setFile(try reportSample(.xlsx), path: DashboardDocument.path)
        let model = ReportFileModel(client: client, day: source.today(), source: source.allCards, files: files)
        await model.openExcel()
        #expect(model.excel != nil)
        #expect(http.requests.map(\.path) == [FieldAPI.myDashboardsPath, "/v1/erp/work-reports/overview", DashboardDocument.path])
    }
}
