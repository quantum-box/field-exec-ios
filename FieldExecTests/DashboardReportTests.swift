import Foundation
import PDFKit
import Testing
@testable import FieldExec

private let company = TenantHeaders(operatorId: "company", platformId: "platform")
private let overview = "/v1/erp/work-reports/overview"
private let layout = #"""
{"dashboards":[
  {"id":"d1","name":"本部の日報","cards":["work-report"],"tables":[],"viewerUserIds":["me"],
   "siteIds":["a","b"],"openOn":"today","reportDates":"daily",
   "workReport":{"title":"各店の報告","columns":[
     {"key":"status","label":"状況"},{"key":"customerCount","label":"来店数"},
     {"key":"netSales","label":"売上"},{"key":"adoption","label":"採用"}
   ]}}
]}
"""#
private let figures = #"""
{"days":[
  {"siteId":"a","siteName":"本店","businessDate":"2026-04-01","indicator":"submitted","needsRecheck":true,
   "report":{"id":"hidden-report-id","templateKey":"basic","netSalesMinor":12345,"customerCount":0,"adoptionStatus":"not_attempted","proxy":true}},
  {"siteId":"b","siteName":"北口店","businessDate":"2026-04-01","indicator":"not_submitted","report":null},
  {"siteId":"secret","siteName":"別の店舗","businessDate":"2026-04-01","indicator":"confirmed","report":{"netSalesMinor":90000}},
  {"siteId":"a","siteName":"前日分","businessDate":"2026-03-31","indicator":"confirmed","report":{"netSalesMinor":99000}}
]}
"""#

@MainActor
struct DashboardReportTests {
    private func client(_ http: StubHTTP) -> FeatureClient {
        .init(http: http, tenant: company, onSessionExpired: {})
    }

    private func sample() throws -> ExecutiveDashboard {
        try #require(try FieldAPI.decodeDashboards(Data(layout.utf8)).first)
    }

    @Test func 二つの許可を最初の位置にまとめ全店舗の権限は広げない() async throws {
        let dashboard = try sample()
        for features: [AppFeature] in [[.reports, .timecard, .executiveDashboard],
                                       [.executiveDashboard, .timecard, .reports], [.reports, .timecard]] {
            #expect(FeaturesModel.visible(features, dashboards: [dashboard]) == [.executiveDashboard, .timecard])
        }
        #expect(ReportSource.list([dashboard], access: .init()).isEmpty)
        #expect(ReportSource.list([dashboard], access: .init(reports: true)) == [.whole])
        let http = StubHTTP()
        http.bodies[FieldAPI.myDashboardsPath] = layout
        http.bodies[FieldAPI.myFeaturesPath] = #"{"features":["executive-dashboard"]}"#
        let features = FeaturesModel(http: http, tenant: company, onSessionExpired: {})
        await features.refresh()
        let model = DashboardModel(client: client(http), features: features, selectedId: "no-longer-shared")
        #expect(model.selected?.id == "d1")
        let day = ReportDay(ymd: "2026-04-01", sales: nil)
        #expect(model.sources.map(\.id) == ["d1"])
        let selected = try #require(model.selected)
        #expect(model.notificationRoute(date: day.ymd) == .file(selected, day))
        http.bodies[FieldAPI.myFeaturesPath] = #"{"features":["reports","executive-dashboard"]}"#
        await features.refresh()
        #expect(features.load == .ready([.executiveDashboard]))
        #expect(model.sources.map(\.id) == ["d1", "store-daily-pl"])
        #expect(model.notificationRoute(date: day.ymd) == .file(.whole, day))
        http.bodies[FieldAPI.myFeaturesPath] = #"{"features":["timecard"]}"#
        await features.refresh()
        #expect(model.sources.isEmpty)
        #expect(model.notificationRoute(date: day.ymd) == nil)
    }

    @Test func 今日のボタンは初期表示にかかわらず日本の午前零時で切り替わる() throws {
        let first = try #require(ISODate.parse("2026-03-31T15:00:00Z"))
        let source = ReportSource(dashboardId: "d", name: "月報", dates: .monthEnd, openOn: .lastMonthEnd)
        #expect(source.today(now: first.addingTimeInterval(-1)).ymd == "2026-03-31")
        #expect(source.today(now: first).ymd == "2026-04-01")
        #expect(FieldDay.ymd(ReportOpenOn.today.businessDate(now: first)) == "2026-04-01")
        #expect(FieldDay.ymd(ReportOpenOn.lastMonthEnd.businessDate(now: first)) == "2026-03-31")
        #expect(FieldDay.ymd(ReportOpenOn.yesterday.businessDate(now: first)) == "2026-03-31")
    }

    @Test func 日報の表示と書き出しは指定日と指定店舗だけでゼロと未入力を区別する() async throws {
        let dashboard = try sample()
        let http = StubHTTP()
        http.bodies[overview] = figures
        let date = try #require(FieldDay.date(ymd: "2026-04-01"))
        let snapshot = await DashboardSnapshot.read(dashboard, day: date, http: http, tenant: company)
        #expect(http.requests.map(\.path) == [overview])
        #expect(http.requests[0].query.map(\.value) == ["2026-04-01", "2026-04-02"])
        let table = try #require(snapshot.tables["work-report"])
        #expect(table.title == "各店の報告")
        #expect(table.columns == ["店舗", "状況", "来店数", "売上", "採用"])
        #expect(table.rows.count == 2)
        #expect(table.rows[0].cells == [.text("本店"), .text("確認待ち・再確認・代理入力"), .amount(0), .amount(12345), .text("未採用")])
        #expect(table.rows[1].cells[2].display == "未入力")
        #expect(table.rows[0].target == .init(siteId: "a", date: "2026-04-01", template: "basic"))
        #expect(snapshot.document(format: .xlsx).sections == [table])
        #expect(snapshot.document(format: .pdf).sections == [table])
    }

    @Test func 日報の金額と引き継ぎメモは指定した列だけを読む() async throws {
        let http = StubHTTP()
        http.bodies[overview] = figures.replacingOccurrences(of: #""customerCount":0"#, with:
            #""customerCount":0,"grossSalesMinor":13000,"discountMinor":655,"refundMinor":0,"transactionCount":10,"groupCount":7,"note":"=引き継ぎ\n朝礼""#)
        let date = try #require(FieldDay.date(ymd: "2026-04-01"))
        var dashboard = try sample()
        for keys in [["note"], ["grossSales", "discount", "refund", "transactionCount", "groupCount"], ["discount", "note"]] {
            let columns = DashboardWorkReport.choices.filter { $0.key == "status" || keys.contains($0.key) }
            dashboard.cards = [.workReport(.init(title: "引き継ぎ", columns: columns))]
            let snapshot = await DashboardSnapshot.read(dashboard, day: date, http: http, tenant: company)
            let query = try #require(http.requests.last?.query)
            #expect(query.contains(.init(name: "includeMeasures", value: "true")) == keys.contains("discount"))
            #expect(query.contains(.init(name: "includeNote", value: "true")) == keys.contains("note"))
            let table = try #require(snapshot.tables["work-report"])
            let cells: [String: DashboardCell] = [
                "grossSales": .amount(13000), "discount": .amount(655), "refund": .amount(0),
                "transactionCount": .amount(10), "groupCount": .amount(7), "note": .text("=引き継ぎ\n朝礼"),
            ]
            #expect(Array(table.rows[0].cells.dropFirst(2)) == keys.compactMap { cells[$0] })
            #expect(table.rows[1].cells.dropFirst(2).allSatisfy { $0.display == "未入力" })
            #expect(snapshot.document(format: .xlsx).sections == [table])
        }
    }

    @Test(arguments: [ReportFormat.pdf, .xlsx])
    func ワンタップでは選択したファイルだけを出力する(format: ReportFormat) async throws {
        let http = StubHTTP()
        http.bodies[overview] = figures
        http.setFile(try reportSample(format), path: DashboardDocument.path)
        http.bodies[FieldAPI.myDashboardsPath] = layout.replacingOccurrences(of: #"["a","b"]"#, with: #"["a"]"#)
            .replacingOccurrences(of: "today", with: "yesterday")
        var dashboard = try sample()
        dashboard.siteIds = ["a"]
        dashboard.openOn = .yesterday
        let source = ReportSource.list([dashboard], access: .init(cards: true))[0]
        let files = ReportFiles(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { files.clear() }
        let model = ReportFileModel(client: client(http), day: .init(ymd: "2026-04-01", sales: nil), source: source, files: files)
        if format == .pdf {
            await model.readPDF()
            guard case .ready(let url) = model.pdf else { Issue.record("PDF がありません"); return }
            #expect(url.lastPathComponent == "本部の日報_2026-04-01.pdf")
            #expect(model.excel == nil)
        } else {
            await model.openExcel()
            #expect(model.excel?.lastPathComponent == "本部の日報_2026-04-01.xlsx")
            #expect(model.pdf == .loading)
        }
        #expect(http.requests.map(\.path) == [FieldAPI.myDashboardsPath, overview, DashboardDocument.path])
        #expect(http.requests.first(where: { $0.path == overview })?.query.last == URLQueryItem(name: "siteId", value: "a"))
        #expect(http.requests.allSatisfy { $0.tenant == company })
        let request = try #require(http.requests.last)
        #expect(request.method == "POST" && request.accept == "*/*")
        let data = try #require(request.body)
        let json = String(decoding: data, as: UTF8.self)
        #expect(json.contains(#""businessDate":"2026-04-01""#))
        #expect(json.contains("\"format\":\"\(format.rawValue)\""))
        #expect(json.contains(#""value":12345"#))
        #expect(!json.contains("siteId") && !json.contains("template") && !json.contains("hidden-report-id"))
        #expect(!json.contains("別の店舗") && !json.contains("北口店") && !json.contains("前日分"))
    }

    @Test(arguments: [ReportFormat.pdf, .xlsx])
    func 同じ日のファイルで取り下げを反映し履歴の別の日は画面に持ち込まない(format: ReportFormat) async throws {
        let http = StubHTTP()
        http.bodies[FieldAPI.myFeaturesPath] = #"{"features":["executive-dashboard"]}"#
        http.bodies[FieldAPI.myDashboardsPath] = layout
        http.bodies[overview] = figures
        http.setFile(try reportSample(format), path: DashboardDocument.path)
        let features = FeaturesModel(http: http, tenant: company, onSessionExpired: {})
        await features.refresh()
        let dashboard = DashboardModel(client: client(http), features: features)
        let date = try #require(FieldDay.date(ymd: "2026-04-01"))
        await dashboard.read(now: date)
        let source = try #require(dashboard.selected)
        let files = ReportFiles(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { files.clear() }

        func preview(_ ymd: String) async throws {
            let file = dashboard.reportFile(day: .init(ymd: ymd, sales: nil), source: source, files: files)
            if format == .pdf {
                await file.readPDF()
                guard case .ready = file.pdf else { Issue.record("PDF がありません"); return }
            } else {
                await file.openExcel()
                #expect(file.excel != nil)
            }
        }

        try await preview("2026-03-31")
        #expect(dashboard.current?.tables["work-report"]?.rows.first?.cells[3] == .amount(12345))
        http.bodies[overview] = #"""
        {"days":[{"siteId":"a","siteName":"本店","businessDate":"2026-04-01","indicator":"drafting",
          "report":{"templateKey":"basic","netSalesMinor":null,"customerCount":null}}]}
        """#
        try await preview("2026-04-01")
        let first = try #require(dashboard.current?.tables["work-report"]?.rows.first)
        #expect(first.cells == [.text("本店"), .text("入力中（未提出）"), .amount(nil), .amount(nil), .text("—")])
        #expect(http.requests.filter { $0.path == overview }.count == 3)
    }

    @Test func 日報だけの履歴と閲覧制限で経理APIにフォールバックしない() async throws {
        let http = StubHTTP()
        http.failures[overview] = .forbidden
        let dashboard = try sample()
        let source = ReportSource.list([dashboard], access: .init(cards: true))[0]
        let history = ReportsModel(client: client(http), source: source, now: { FieldDay.date(ymd: "2026-04-02")! })
        await history.refresh()
        #expect(history.load == .ready([ReportDay(ymd: "2026-04-01", sales: nil)]))
        #expect(http.requests.isEmpty)
        let snapshot = await DashboardSnapshot.read(dashboard, day: Date(), http: http, tenant: company)
        #expect(snapshot.tables["work-report"]?.lines == ["日報を見る権限がありません。"])
        #expect(http.requests.map(\.path) == [overview])
    }

    @Test func 当日の表と累計の表は期間ごとに一度だけ読む() async throws {
        let http = StubHTTP()
        http.bodies[ReportsModel.path] = #"""
        {"businessDate":"2026-04-01","title":"店舗別日次PL","sites":[{"siteName":"東京","sales":{"daySales":42},"fl":{"total":{"actualBp":2540}}}]}
        """#
        let sales = DashboardTable(id: "table-1", title: "当日", columns: [.init(key: "daySales", label: "実績")], period: "day")
        let dashboard = ExecutiveDashboard(id: "one", name: "営業", cards: [.table(sales), .table(.overview), .card(.headline)])
        let snapshot = await DashboardSnapshot.read(dashboard, day: FieldDay.date(ymd: "2026-04-01")!, http: http, tenant: company)
        #expect(http.requests.count == 2)
        #expect(http.requests.allSatisfy { $0.query.contains(URLQueryItem(name: "dashboardId", value: "one")) })
        #expect(http.requests.filter { $0.query.contains(URLQueryItem(name: "period", value: "day")) }.count == 1)
        #expect(snapshot.tables["table-1"]?.rows.first?.cells == [.text("東京"), .amount(42)])
        #expect(snapshot.tables["store-pl"]?.rows.first?.cells[4] == .rate(2540))
        #expect(snapshot.document(format: .pdf).sections.map(\.title) == ["当日", "店舗別の日次PL", "今日の結論"])
    }

    @Test func 日報と表と速報を本店だけに絞ると画面とファイルと合計に他店が入らない() async throws {
        let demo = DemoFieldHTTP()
        let client = FeatureClient(http: demo, tenant: DemoFieldHTTP.headers, onSessionExpired: {})
        var draft = DemoFieldHTTP.sampleTemplate.applying(["table-1"], to: DashboardDraft())
        draft.cards += ["store-sales", "store-pl"]
        draft.siteIds = ["s2"]
        draft.viewerUserIds = ["me"]
        let saved = try await client.send("POST", FieldAPI.adminDashboardsPath, body: draft)
        let id = try #require(try FieldJSON.decode(DashboardDraft.self, from: saved).id)
        let shares = try await FieldAPI(http: demo).listMyDashboards(tenant: DemoFieldHTTP.headers)
        let selected = try #require(shares.first { $0.id == id })
        let date = try #require(FieldDay.date(ymd: "2026-04-01"))
        let result = await DashboardSnapshot.read(selected, day: date, http: demo, tenant: DemoFieldHTTP.headers)
        try result.checkForExport()
        let day = try #require(draft.tables.first)
        let detail = try #require(result.tables[day.id])
        #expect(result.tables["work-report"]?.rows.count == 1)
        #expect(detail.rows.first?.cells == [.text("本店"), .amount(190000), .amount(183500)])
        #expect(detail.rows.last?.cells.last == .amount(183500))
        let workbook = try DemoDashboardFile.answer(JSONEncoder().encode(result.document(format: .xlsx)))
        let sheet = String(decoding: workbook, as: UTF8.self)
        #expect(sheet.contains("本店") && !sheet.contains("駅前店") && !sheet.contains("商店街店"))
        let legacy = try await client.file(ReportsModel.path, [
            ("businessDate", "2026-04-01"), ("dashboardId", id), ("format", "xlsx"),
        ])
        let tableOnly = String(decoding: legacy, as: UTF8.self)
        #expect(tableOnly.contains("本店") && !tableOnly.contains("駅前店") && !tableOnly.contains("商店街店"))
    }

    @Test func 範囲外の店舗を含むPLは合計も使わず書き出しを止める() async throws {
        let http = StubHTTP()
        http.bodies[ReportsModel.path] = #"""
        {"businessDate":"2026-04-01","title":"店舗別日次PL","sites":[{"siteId":"s2","siteName":"本店"},{"siteId":"s3","siteName":"対象外"}]}
        """#
        let dashboard = ExecutiveDashboard(id: "one", name: "営業", cards: [.table(.overview)], siteIds: ["s2"])
        let snapshot = await DashboardSnapshot.read(dashboard, day: FieldDay.date(ymd: "2026-04-01")!, http: http, tenant: company)
        #expect(http.requests.first?.query.contains(URLQueryItem(name: "siteIds", value: "s2")) == true)
        #expect(snapshot.tables["store-pl"]?.rows.isEmpty == true)
        #expect(throws: FieldAPIError.network) { try snapshot.checkForExport() }
    }

    @Test func 店舗が変わると表だけの履歴と旧レポートも閉じる() throws {
        var dashboard = try sample()
        dashboard.cards = [.table(.overview)]
        dashboard.hasTables = true
        let access = DashboardAccess(cards: true, reports: true)
        let shared = ReportSource.list([dashboard], access: access)
        let tables = shared[0].tableSource
        let legacy = ReportSource.list([dashboard], access: .init(reports: true))[0]
        #expect(tables.isAvailable(in: shared))
        #expect(legacy.dashboard == nil)
        #expect(!tables.isAvailable(in: ReportSource.list([dashboard], access: .init(cards: true))))
        dashboard.siteIds = ["b"]
        #expect(!tables.isAvailable(in: ReportSource.list([dashboard], access: access)))
        #expect(!legacy.isAvailable(in: ReportSource.list([dashboard], access: .init(reports: true))))
    }

    @Test func 自分に未共有の配置も管理者は編集対象に選べる() async {
        let http = StubHTTP()
        http.bodies[FieldAPI.myFeaturesPath] = #"{"features":["timecard","executive-dashboard"]}"#
        http.bodies[FieldAPI.myDashboardsPath] = #"{"dashboards":[]}"#
        http.bodies[FieldAPI.adminDashboardsPath] = layout
        let features = FeaturesModel(http: http, tenant: company, onSessionExpired: {})
        await features.refresh()
        #expect(features.load == .ready([.timecard, .executiveDashboard]))
        #expect(features.managedDashboards?.first?.name == "本部の日報")
        #expect(features.dashboards == [])
        http.failures[FieldAPI.adminDashboardsPath] = .forbidden
        await features.refresh()
        #expect(features.managedDashboards == nil)
        #expect(features.load == .ready([.timecard]))
    }

    @Test func 日本時間の深夜に画面の読み取り対象を切り替える() async throws {
        let http = StubHTTP()
        http.bodies[FieldAPI.myFeaturesPath] = #"{"features":["executive-dashboard"]}"#
        http.bodies[FieldAPI.myDashboardsPath] = layout
        http.bodies[overview] = figures
        let features = FeaturesModel(http: http, tenant: company, onSessionExpired: {})
        await features.refresh()
        let model = DashboardModel(client: client(http), features: features)
        let first = try #require(ISODate.parse("2026-03-31T15:00:00Z"))
        await model.read(now: first.addingTimeInterval(-1))
        #expect(model.current?.businessDate == "2026-03-31")
        var time = first.addingTimeInterval(-0.08)
        try await model.waitForNextDay {
            defer { time = first }
            return time
        }
        #expect(model.today == "2026-04-01")
        #expect(model.current?.businessDate == "2026-04-01")
        #expect(model.current?.tables["work-report"]?.rows.count == 2)
    }

    @Test func 画面を閉じたときは日付の更新も止まる() async throws {
        let http = StubHTTP()
        let features = FeaturesModel(http: http, tenant: company, onSessionExpired: {})
        let model = DashboardModel(client: client(http), features: features)
        let first = try #require(ISODate.parse("2026-03-31T15:00:00Z"))
        await model.read(now: first.addingTimeInterval(-1))
        let timer = Task {
            try await model.waitForNextDay { first.addingTimeInterval(-0.1) }
        }
        timer.cancel()
        await #expect(throws: CancellationError.self) { try await timer.value }
        #expect(model.today == "2026-03-31")
    }

    @Test func 共有の変更や通信失敗では古いファイルを作らない() async throws {
        let http = StubHTTP()
        let source = ReportSource.list([try sample()], access: .init(cards: true))[0]
        let model = ReportFileModel(client: client(http), day: .init(ymd: "2026-04-01", sales: nil), source: source)
        http.bodies[FieldAPI.myDashboardsPath] = #"{"dashboards":[]}"#
        await model.readPDF()
        #expect(model.pdf == .problem(.changed))
        #expect(http.requests.map(\.path) == [FieldAPI.myDashboardsPath])
        http.bodies[FieldAPI.myDashboardsPath] = layout
        http.failures[overview] = .forbidden
        await model.readPDF()
        #expect(model.pdf == .problem(.forbidden))
        http.failures[overview] = .network
        await model.openExcel()
        #expect(model.excel == nil && model.excelFailure != nil)
        #expect(!http.requests.contains(where: { $0.method == "POST" }))
    }

    @Test func 壊れたファイルをプレビューせず正常なファイルで再試行できる() async throws {
        let http = StubHTTP()
        let files = ReportFiles(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        defer { files.clear() }
        let model = ReportFileModel(client: client(http), day: .init(ymd: "2026-04-01", sales: nil), files: files)
        http.bodies[ReportsModel.path] = "<html>unexpected response</html>"
        await model.readPDF()
        #expect(model.pdf == .problem(.unavailableFile))
        http.bodies[ReportsModel.path] = "PK\u{03}\u{04}"
        await model.openExcel()
        #expect(model.excel == nil && model.excelFailure == ReportProblem.unavailableFile.message)
        #expect(!FileManager.default.fileExists(atPath: files.root.path))
        http.setFile(try reportSample(.xlsx), path: ReportsModel.path)
        await model.openExcel()
        #expect(model.excel != nil && model.excelFailure == nil)
    }

    @Test func 見本のファイルにも指定の列と提出した内容を載せる() async throws {
        let http = StubHTTP()
        http.bodies[overview] = figures
        let date = try #require(FieldDay.date(ymd: "2026-04-01"))
        let snapshot = await DashboardSnapshot.read(try sample(), day: date, http: http, tenant: company)
        func data(_ format: ReportFormat) throws -> Data {
            try DemoDashboardFile.answer(JSONEncoder().encode(snapshot.document(format: format)))
        }
        let pdf = try #require(try PDFDocument(data: data(.pdf)))
        #expect(pdf.pageCount == 1)
        let content = pdf.string ?? ""
        #expect(content.contains("各店の報告") && content.contains("12,345"))
        let workbook = try data(.xlsx)
        #expect(ReportFormat.xlsx.canPreview(workbook))
        let sheet = String(decoding: workbook, as: UTF8.self)
        #expect(sheet.contains("来店数") && sheet.contains("北口店") && sheet.contains("未入力"))
        #expect(sheet.contains(#"<c t="n"><v>12345</v></c>"#))
        #expect(sheet.contains(#"<c t="n"><v>0</v></c>"#))
        #expect(!sheet.contains("別の店舗"))
    }

    @Test func 複製は列と店舗を保ち元の共有先を外して新しく保存する() async throws {
        let http = StubHTTP()
        http.bodies[FieldAPI.adminDashboardsPath] = layout.replacingOccurrences(of: #"["me"]"#, with: #"["me","other"]"#)
        http.bodies["/v1/field/iam/users"] = #"{"users":[{"id":"me","email":"me@example.com"},{"id":"other","email":"other@example.com"}]}"#
        let editor = DashboardEditor(target: .duplicate("d1"), client: client(http), email: "Me@example.com")
        await editor.load()
        #expect(editor.loaded && editor.draft.id == nil)
        #expect(editor.draft.name == "本部の日報（コピー）")
        #expect(editor.draft.viewerUserIds == ["me"])
        #expect(editor.draft.siteIds == ["a", "b"])
        #expect(editor.draft.workReport?.columns.map(\.label) == ["状況", "来店数", "売上", "採用"])
        #expect(http.requests.allSatisfy { $0.method == "GET" })
        editor.draft.name = "店長用の日報"
        http.bodies[FieldAPI.adminDashboardsPath] = #"{"id":"d2"}"#
        let id = await editor.save()
        #expect(id == "d2")
        let request = try #require(http.requests.last)
        #expect(request.method == "POST" && request.path == FieldAPI.adminDashboardsPath)
        let saved = try JSONDecoder().decode(DashboardDraft.self, from: try #require(request.body))
        #expect(saved == editor.draft)
    }

    @Test func 同じメールの人が複数いるときは複製の共有先を選ばない() async throws {
        let http = StubHTTP()
        let name = String(repeating: "店", count: 40)
        http.bodies[FieldAPI.adminDashboardsPath] = layout.replacingOccurrences(of: "本部の日報", with: name)
        http.bodies["/v1/field/iam/users"] = #"{"users":[{"id":"me","email":"same@example.com"},{"id":"other","email":"same@example.com"}]}"#
        let editor = DashboardEditor(target: .duplicate("d1"), client: client(http), email: "same@example.com")
        await editor.load()
        #expect(editor.loaded && editor.draft.viewerUserIds.isEmpty)
        #expect(editor.draft.name.hasSuffix("（コピー）") && editor.draft.problem == nil)
        #expect(editor.draft.name.unicodeScalars.count == 40)
    }

    @Test func 編集は管理用の共有先と店舗を維持し他の変更を上書きしない() async throws {
        let http = StubHTTP()
        http.bodies[FieldAPI.adminDashboardsPath] = layout.replacingOccurrences(of: #"["me"]"#, with: #"["me","other"]"#)
        http.bodies[FieldAPI.myDashboardsPath] = layout
        http.bodies["/v1/field/iam/users"] = #"{"users":[{"id":"me","name":"自分","email":"me@example.com"}]}"#
        http.bodies[FieldAPI.adminDashboardsPath + "/d1"] = #"{"id":"d1"}"#
        let editor = DashboardEditor(target: .edit("d1"), client: client(http), email: "me@example.com")
        await editor.load()
        #expect(editor.draft.viewerUserIds == ["me", "other"])
        editor.draft.workReport?.columns.swapAt(1, 2)
        editor.draft.addTable()
        #expect(editor.draft.problem == nil)
        #expect(await editor.save() == "d1")
        let put = try #require(http.requests.last)
        #expect(put.method == "PUT")
        let saved = try JSONDecoder().decode(DashboardDraft.self, from: try #require(put.body))
        #expect(saved.viewerUserIds == ["me", "other"])
        #expect(saved.siteIds == ["a", "b"])
        #expect(saved.workReport?.columns.map(\.key) == ["status", "netSales", "customerCount", "adoption"])
        http.bodies[FieldAPI.adminDashboardsPath] = layout
        #expect(await editor.save() == nil)
        #expect(http.requests.filter { $0.method == "PUT" }.count == 1)
    }
}
