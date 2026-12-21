import Foundation
import PDFKit
import Testing
@testable import FieldExec

private let tenant = TenantHeaders(operatorId: "op", platformId: "pf")

@MainActor
private func client(_ http: FieldHTTP, expired: @escaping @MainActor () -> Void = {}) -> FeatureClient {
    FeatureClient(http: http, tenant: tenant, onSessionExpired: expired)
}

@MainActor
func reportSample(_ format: ReportFormat) throws -> Data {
    try DemoReport.answer([.init(name: "businessDate", value: "2026-03-03"), .init(name: "format", value: format.rawValue)])
}

private func now(_ ymd: String) -> Date { FieldDay.date(ymd: ymd)!.addingTimeInterval(9 * 3600) }

/// 返事が届く前に、画面を離れたことにする API。
private struct LateHTTP: FieldHTTP {
    let leave: @MainActor @Sendable () -> Void

    func send(_ request: FieldRequest) async throws -> Data {
        await leave()
        return Data("file".utf8)
    }
}

@MainActor
struct ReportTests {
    private func query(_ request: FieldRequest) -> [String: String] {
        Dictionary(uniqueKeysWithValues: request.query.map { ($0.name, $0.value ?? "") })
    }

    @Test func 終わった日だけを新しい順に並べる() {
        let month = ReportMonth.latest(now: now("2026-03-04"))
        #expect(month.days(now: now("2026-03-04")) == ["2026-03-03", "2026-03-02", "2026-03-01"])
        // 1 日は昨日が前の月なので、前の月を出す。年をまたいでも同じ。
        let newYear = ReportMonth.latest(now: now("2026-01-01"))
        #expect(newYear.label == "2025年12月")
        #expect(newYear.days(now: now("2026-01-01")).first == "2025-12-31")
        #expect(newYear.adding(months: -10).days(now: now("2026-01-01")).count == 28)
    }

    @Test func 売上が入っていない日が分かる() async {
        let http = StubHTTP()
        http.bodies[ReportsModel.path] = #"""
        {"title":"日次PL","sites":[{"siteId":"a"}],"daily":[
          {"date":"2026-03-01","sales":120000},{"date":"2026-03-02","sales":null}]}
        """#
        let model = ReportsModel(client: client(http), now: { now("2026-03-04") })
        await model.refresh()
        #expect(model.title == "日次PL")
        #expect(model.load == .ready([
            ReportDay(ymd: "2026-03-03", sales: nil), ReportDay(ymd: "2026-03-02", sales: nil),
            ReportDay(ymd: "2026-03-01", sales: 120_000),
        ]))
        #expect(query(http.requests[0]) == ["businessDate": "2026-03-03"])

        // 先の月へは進まない。前の月は月末の日で読む。
        await model.show(monthsFromCurrent: 1)
        #expect(http.requests.count == 1)
        await model.show(monthsFromCurrent: -1)
        #expect(query(http.requests[1]) == ["businessDate": "2026-02-28"])
        #expect(model.hasNextMonth)
    }

    @Test func 表のあるダッシュボードだけをレポートに並べ最後に全部の数字を置く() async throws {
        let http = StubHTTP()
        http.bodies[FieldAPI.myDashboardsPath] = #"""
        {"dashboards":[
          {"id":"d1","name":"毎朝の数字","cards":["sales","table-1"],"tables":[{"id":"table-1","title":"売上","columns":[]}]},
          {"id":"d2","name":"カードだけ","cards":["sales"]},
          {"id":"d3","name":"店長用","cards":["table-1"],"tables":[{"id":"table-1","title":"FL","columns":[]}]}
        ]}
        """#
        let dashboards = try await FieldAPI(http: http).listMyDashboards(tenant: tenant)
        let access = DashboardAccess(reports: true)
        #expect(ReportSource.list(dashboards, access: access).map(\.name) == ["毎朝の数字", "店長用", "店舗別の日次PL"])

        // ダッシュボードが読めなくても、許可された全店舗の数字は見られる。
        #expect(ReportSource.list([], access: access) == [.whole])
    }

    @Test func 管理者が決めた日の並べ方と開く月を読む() async throws {
        let http = StubHTTP()
        http.bodies[FieldAPI.myDashboardsPath] = #"""
        {"dashboards":[
          {"id":"d1","name":"月次","cards":["table-1"],"tables":[{"id":"table-1","title":"売上","columns":[]}],
           "reportDates":"monthEnd","openOn":"yesterday"},
          {"id":"d2","name":"前月から","cards":["table-1"],"tables":[{"id":"table-1","title":"売上","columns":[]}],
           "openOn":"lastMonthEnd"},
          {"id":"d3","name":"知らない値","cards":["table-1"],"tables":[{"id":"table-1","title":"売上","columns":[]}],
           "reportDates":"weekly"}
        ]}
        """#
        let dashboards = try await FieldAPI(http: http).listMyDashboards(tenant: tenant)
        let sources = ReportSource.list(dashboards, access: DashboardAccess(reports: true))
        #expect(sources[0].dates == .monthEnd)
        #expect(sources[1].openOn == .lastMonthEnd)
        #expect(sources[2].dates == .daily)
    }

    @Test func 月末だけなら締めた月から12か月分の月末を並べる() async {
        let http = StubHTTP()
        http.bodies[ReportsModel.path] = #"{"title":"日次PL","sites":[{"siteId":"a"}],"daily":[]}"#
        let source = ReportSource(dashboardId: "exd_1", name: "月次", dates: .monthEnd)
        let model = ReportsModel(client: client(http), source: source, now: { now("2026-03-04") })
        await model.refresh()
        #expect(model.periodLabel == "2025年3月〜2026年2月")
        #expect(query(http.requests[0]) == ["businessDate": "2026-02-28", "dashboardId": "exd_1"])
        guard case let .ready(days) = model.load else { Issue.record("並んでいない"); return }
        #expect(days.count == 12)
        #expect(days.first == ReportDay(ymd: "2026-02-28", sales: nil, monthly: true))
        #expect(days.first?.label == "2026年2月")
        #expect(days.last?.ymd == "2025-03-31")
        // 先へは進まず、前へは 12 か月ずつ。
        #expect(!model.hasNextMonth)
        await model.show(monthsFromCurrent: -1)
        #expect(model.periodLabel == "2024年3月〜2025年2月")
    }

    @Test func 前の月から開く() {
        let source = ReportSource(dashboardId: "exd_1", name: "前月", openOn: .lastMonthEnd)
        let model = ReportsModel(client: client(StubHTTP()), source: source, now: { now("2026-03-04") })
        #expect(model.month.label == "2026年2月")
        #expect(model.hasNextMonth)
    }

    @Test func ダッシュボードのレポートはその名前で読みファイルにも付ける() async throws {
        let http = StubHTTP()
        http.bodies[ReportsModel.path] = #"{"title":"日次PL","sites":[{"siteId":"a"}],"daily":[]}"#
        let source = ReportSource(dashboardId: "exd_1", name: "店長/用")
        let model = ReportsModel(client: client(http), source: source, now: { now("2026-03-04") })
        await model.refresh()
        #expect(model.title == "店長/用")
        #expect(query(http.requests[0]) == ["businessDate": "2026-03-03", "dashboardId": "exd_1"])

        http.setFile(try reportSample(.pdf), path: ReportsModel.path)
        let files = ReportFiles(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        let file = ReportFileModel(
            client: client(http), day: ReportDay(ymd: "2026-03-03", sales: nil), source: source, files: files
        )
        await file.readPDF()
        guard case let .ready(url) = file.pdf else { Issue.record("PDF を読めていない"); return }
        #expect(url.lastPathComponent == "店長用_2026-03-03.pdf")
        #expect(query(http.requests[1]) == ["businessDate": "2026-03-03", "format": "pdf", "dashboardId": "exd_1"])
        files.clear()
    }

    @Test func 読めない理由を分けて出す() async {
        let http = StubHTTP()
        http.failures[ReportsModel.path] = .forbidden
        let model = ReportsModel(client: client(http))
        await model.refresh()
        #expect(model.load == .problem(.forbidden))
        http.failures = [:]
        http.bodies[ReportsModel.path] = #"{"title":"日次PL","sites":[],"daily":[]}"#
        await model.refresh()
        #expect(model.load == .problem(.noStores))
    }

    @Test func 選んだ日のファイルを読み消すと残らない() async throws {
        let http = StubHTTP()
        http.setFile(try reportSample(.pdf), path: ReportsModel.path)
        let files = ReportFiles(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        let model = ReportFileModel(client: client(http), day: ReportDay(ymd: "2026-03-03", sales: nil), files: files)
        await model.readPDF()
        let workbook = try reportSample(.xlsx)
        http.setFile(workbook, path: ReportsModel.path)
        await model.openExcel()
        #expect(http.requests.map { query($0)["format"] } == ["pdf", "xlsx"])
        #expect(http.requests.allSatisfy { $0.accept == "*/*" && query($0)["businessDate"] == "2026-03-03" })
        let excel = try #require(model.excel)
        #expect(excel.lastPathComponent == "店舗別の日次PL_2026-03-03.xlsx")
        #expect(try Data(contentsOf: excel) == workbook)
        files.clear()
        #expect(!FileManager.default.fileExists(atPath: files.root.path))
    }

    @Test func Excelだけ読めなくてもPDFは残る() async throws {
        let http = StubHTTP()
        http.setFile(try reportSample(.pdf), path: ReportsModel.path)
        let files = ReportFiles(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        var expired = false
        let model = ReportFileModel(
            client: client(http, expired: { expired = true }), day: ReportDay(ymd: "2026-03-03", sales: nil), files: files
        )
        await model.readPDF()
        http.failures[ReportsModel.path] = .network
        await model.openExcel()
        #expect(model.excelFailure != nil && model.excel == nil && !model.readingExcel)
        if case .ready = model.pdf {} else { Issue.record("PDF が消えた") }
        http.failures[ReportsModel.path] = .unauthorized
        await model.openExcel()
        #expect(expired)
        files.clear()
    }

    @Test func 片付けたあとに届いたファイルは残さない() async {
        let files = ReportFiles(root: URL.temporaryDirectory.appending(path: UUID().uuidString))
        let http = LateHTTP { files.clear() }
        let model = ReportFileModel(client: client(http), day: ReportDay(ymd: "2026-03-03", sales: nil), files: files)
        await model.openExcel()
        await model.readPDF()
        #expect(model.excel == nil && model.excelFailure == nil && !model.readingExcel)
        #expect(model.pdf == .loading)
        #expect(!FileManager.default.fileExists(atPath: files.root.path))
    }

    @Test func 見本のPDFとExcelが開ける() throws {
        let day = URLQueryItem(name: "businessDate", value: "2026-03-03")
        let pdf = try DemoReport.answer([day, URLQueryItem(name: "format", value: "pdf")])
        #expect(PDFDocument(data: pdf)?.pageCount == 1)
        let excel = try DemoReport.answer([day, URLQueryItem(name: "format", value: "xlsx")])
        #expect(excel.starts(with: Data("PK".utf8)))
    }
}
