import Foundation
import Testing
@testable import FieldExec

private let tenant = TenantHeaders(operatorId: "op", platformId: "pf")

@MainActor
private func client(_ http: FieldHTTP) -> FeatureClient {
    FeatureClient(http: http, tenant: tenant, onSessionExpired: {})
}

@MainActor
struct FeatureListTests {
    private func model(_ http: StubHTTP) -> FeaturesModel {
        FeaturesModel(http: http, tenant: tenant, onSessionExpired: {})
    }

    @Test func 管理者が決めた画面だけを出し知らない画面は無視する() async {
        let http = StubHTTP()
        http.bodies[FieldAPI.myFeaturesPath] = #"{"features":["timecard","future-screen","reservations","timecard"]}"#
        let model = model(http)
        await model.refresh()
        #expect(model.load == .ready([.timecard, .reservations]))
        // ダッシュボードを出さない人のためには、ダッシュボードを読みに行かない。
        #expect(http.requests.map(\.path) == [FieldAPI.myFeaturesPath])
    }

    @Test func 設定を変えると次に読んだときに画面が変わる() async {
        let http = StubHTTP()
        http.bodies[FieldAPI.myFeaturesPath] = #"{"features":["timecard"]}"#
        let model = model(http)
        await model.refresh()
        http.bodies[FieldAPI.myFeaturesPath] = #"{"features":["work-reports"]}"#
        await model.refreshIfStale(after: -1)
        #expect(model.load == .ready([.workReports]))
        // 読めなかったら、前の画面を残す。
        http.failures[FieldAPI.myFeaturesPath] = .network
        await model.refresh()
        #expect(model.load == .ready([.workReports]))
    }

    @Test func ダッシュボードは共有された人にだけ管理者の付けた名前で出す() async {
        let http = StubHTTP()
        http.bodies[FieldAPI.myFeaturesPath] = #"{"features":["executive-dashboard","timecard"]}"#
        http.bodies[FieldAPI.myDashboardsPath] = #"{"dashboards":[]}"#
        let staff = model(http)
        await staff.refresh()
        #expect(staff.load == .ready([.timecard]))

        http.bodies[FieldAPI.myDashboardsPath] = #"{"dashboards":[{"id":"d","name":"毎朝の数字","cards":["sales"]}]}"#
        let owner = model(http)
        await owner.refresh()
        #expect(owner.load == .ready([.executiveDashboard, .timecard]))
        #expect(owner.title(of: .executiveDashboard) == "毎朝の数字")
    }

    @Test func 共有がまだでもほかに画面がなければ案内のために残す() {
        #expect(FeaturesModel.visible([.executiveDashboard], dashboards: []) == [.executiveDashboard])
        #expect(FeaturesModel.visible([.executiveDashboard, .timecard], dashboards: nil)
            == [.executiveDashboard, .timecard])
    }

    @Test func タブに入り切らない画面はその他に回す() {
        let all = AppFeature.allCases
        #expect(AppFeature.tabs(Array(all.prefix(5))).more.isEmpty)
        let (shown, more) = AppFeature.tabs(all)
        #expect(shown.count == 4 && shown + more == all)
    }

    @Test func 最初に読めなければ読めなかったと出す() async {
        let http = StubHTTP()
        http.failures[FieldAPI.myFeaturesPath] = .network
        let model = model(http)
        await model.refresh()
        #expect(model.load == .failed)
    }
}

@MainActor
struct TimecardTests {
    private func attendance(_ id: String, out: String? = nil, breakAt: String? = nil) -> Attendance {
        Attendance(id: id, date: "2026-03-15", clockIn: "2026-03-15T00:00:00.123456Z", clockOut: out,
                   breakMinutes: 0, breakStartedAt: breakAt)
    }

    @Test func 状態で押せるボタンが決まる() {
        #expect(TimecardStatus(history: []).actions == [.clockIn])
        #expect(TimecardStatus(history: [attendance("1")]).actions == [.breakStart, .clockOut])
        #expect(TimecardStatus(history: [attendance("1", breakAt: "2026-03-15T03:00:00Z")]).actions
            == [.breakEnd, .clockOut])
        #expect(TimecardStatus(history: [attendance("1"), attendance("2")]).actions.isEmpty)
        #expect(TimecardStatus(history: [attendance("1")]).detail(today: "2026-03-15").hasPrefix("09:00 から勤務中"))
    }

    @Test func 失敗して押し直すときは同じキーで送る() async throws {
        let http = StubHTTP()
        http.bodies[TimecardModel.path] = #"{"items":[]}"#
        http.failures["/v1/erp/hrm/me/clock-in"] = .network
        let model = TimecardModel(client: client(http))
        await model.refresh()
        await model.punch(.clockIn)
        #expect(model.failure != nil)
        http.failures = [:]
        http.bodies["/v1/erp/hrm/me/clock-in"] = "{}"
        await model.punch(.clockIn)
        #expect(model.message == "出勤を記録しました。")
        let keys = try http.requests.filter { $0.method == "POST" }
            .map { try JSONDecoder().decode([String: String].self, from: #require($0.body))["requestId"] }
        #expect(keys.count == 2 && keys[0] != nil && keys[0] == keys[1])
        // 記録できたあとの打刻は、別のキーになる。
        await model.punch(.clockIn)
        let last = try JSONDecoder().decode([String: String].self, from: #require(
            http.requests.last { $0.method == "POST" }?.body))
        #expect(last["requestId"] != keys[0])
    }

    @Test func 記録のあと読み直せなければ押し直しも同じキーで送る() async throws {
        let http = StubHTTP()
        http.bodies[TimecardModel.path] = #"{"items":[]}"#
        http.bodies["/v1/erp/hrm/me/clock-in"] = "{}"
        let model = TimecardModel(client: client(http))
        await model.refresh()
        http.failures[TimecardModel.path] = .network
        await model.punch(.clockIn)
        await model.punch(.clockIn)
        let keys = try http.requests.filter { $0.method == "POST" }
            .map { try JSONDecoder().decode([String: String].self, from: #require($0.body))["requestId"] }
        #expect(keys.count == 2 && keys[0] == keys[1])
    }

    @Test func スタッフと紐付いていないときは理由を出す() async {
        let model = TimecardModel(client: client(StubHTTP()))
        await model.refresh()
        #expect(model.load == .problem(.notLinked))
    }

    @Test func 見本では出勤から退勤まで進む() async {
        let model = TimecardModel(client: client(DemoFieldHTTP()))
        await model.refresh()
        for action in PunchAction.allCases { await model.punch(action) }
        #expect(model.failure == nil)
        #expect(model.history.count == 2)
        #expect(model.history[0].clockOut != nil)
    }
}

@MainActor
struct ShiftAndReservationTests {
    @Test func 二週間分の日をシフトのない日も並べる() async {
        let http = StubHTTP()
        http.bodies[ShiftsModel.path] = """
        {"items":[{"id":"2","date":"2026-03-16","startTime":"13:00:00","endTime":"18:00:00"},
                  {"id":"1","date":"2026-03-16","startTime":"09:00:00","endTime":"12:00:00","breakMinutes":0}]}
        """
        let model = ShiftsModel(client: client(http))
        // 日本時間では 3/15 の 0:30。端末の地域で 3/14 にしない。
        await model.refresh(now: ISODate.parse("2026-03-14T15:30:00Z")!)
        guard case let .ready(days) = model.load else { Issue.record("読めていない"); return }
        #expect(days.count == 14)
        #expect(days[0].shifts.isEmpty)
        #expect(days[1].shifts.map(\.span) == ["09:00〜12:00", "13:00〜18:00"])
        #expect(http.requests[0].query.map(\.value) == ["2026-03-15", "2026-03-28"])
    }

    @Test func 予約は早い順に並べ取り消した予約を外す() async {
        let http = StubHTTP()
        func item(_ id: String, _ start: String, _ status: String) -> String {
            #"{"id":"\#(id)","reservationNumber":"R\#(id)","startsAt":"\#(start)","endsAt":"\#(start)","status":"\#(status)","customerPhone":"03-0000-0000"}"#
        }
        http.bodies[ReservationsModel.path] = """
        {"items":[\(item("1", "2026-03-15T09:00:00Z", "confirmed")),\(item("2", "2026-03-15T03:00:00+00:00", "requested")),
        \(item("3", "2026-03-15T04:00:00Z", "cancelled"))],"total":5}
        """
        let model = ReservationsModel(client: client(http), now: ISODate.parse("2026-03-15T01:00:00Z")!)
        await model.refresh()
        guard case let .ready(items, unread) = model.load else { Issue.record("読めていない"); return }
        #expect(items.map(\.id) == ["2", "1"])
        #expect(unread == 2)
        #expect(items[0].phoneURL?.absoluteString == "tel:0300000000")
        let query = Dictionary(uniqueKeysWithValues: http.requests[0].query.map { ($0.name, $0.value ?? "") })
        #expect(query["from"] == "2026-03-14T15:00:00.000Z")
        #expect(query["to"] == "2026-03-15T15:00:00.000Z")
    }

    @Test func 見る権限がないときはそう出す() async {
        let http = StubHTTP()
        http.failures[ReservationsModel.path] = .forbidden
        let model = ReservationsModel(client: client(http))
        await model.refresh()
        #expect(model.load == .forbidden)
    }
}

@MainActor
struct WorkReportTests {
    private let template = ReportTemplate(
        key: "daily", name: "日報", currency: "JPY", attachmentsRequired: false,
        items: [
            .init(measureKey: "gross_sales", category: nil, taxRateBp: nil, label: "売上", required: true),
            .init(measureKey: "discount", category: nil, taxRateBp: nil, label: "値引", required: false),
            .init(measureKey: "payment", category: "cash", taxRateBp: nil, label: "現金", required: false),
            .init(measureKey: "net_sales_by_tax_rate", category: "standard", taxRateBp: 1000, label: "10%", required: false),
            .init(measureKey: "customer_count", category: nil, taxRateBp: nil, label: "客数", required: false),
        ]
    )

    private func form(_ values: [Int: String]) -> ReportForm {
        var form = ReportForm()
        for (index, value) in values { form.amounts[template.items[index].id] = value }
        return form
    }

    @Test func 入力をAPIの形にし空の客数は0にしない() {
        let measures = form([0: "１１,０００円", 1: "1000", 2: "10000", 3: "10000"]).measures(template)
        #expect(measures.grossSalesMinor == 11_000)
        #expect(measures.netSales == 10_000)
        #expect(measures.customerCount == nil)
        #expect(measures.taxLines == [.init(taxCategory: "standard", taxRateBp: 1000, netAmountMinor: 9091, taxAmountMinor: 909)])
        // 読み戻しても同じ入力になる。
        let back = ReportForm(template: template, content: .init(measures: measures, note: nil, attachments: []))
        #expect(back.measures(template) == measures)
    }

    @Test func 合わない内訳と足りない入力は提出の前に止める() {
        #expect(form([:]).issues(template, attachments: 0) == ["売上を入力してください。"])
        #expect(form([0: "-9223372036854775808"]).issues(template, attachments: 0) == ["売上は整数で入力してください。"])
        #expect(form([0: "1.5"]).issues(template, attachments: 0) == ["売上は整数で入力してください。"])
        #expect(form([0: "1000", 2: "900"]).issues(template, attachments: 0).count == 1)
        #expect(form([0: "1000", 2: "1000", 4: "0"]).issues(template, attachments: 0).isEmpty)
    }

    private func defaults() -> UserDefaults { UserDefaults(suiteName: "test-\(UUID().uuidString)")! }

    @Test func 見本の日報を提出すると確認待ちになり直せなくなる() async {
        let model = WorkReportModel(client: client(DemoFieldHTTP()), user: "u", defaults: defaults())
        await model.start()
        #expect(model.load == .ready)
        await model.save(submit: true)
        #expect(model.failure == "売上を入力してください。")
        model.form.amounts["gross_sales::"] = "120000"
        await model.save(submit: true)
        #expect(model.message == "日報を提出しました。")
        #expect(model.report?.status == "submitted")
        #expect(!model.canEdit)
        #expect(model.form.amounts["gross_sales::"] == "120000")
    }

    @Test func 送れなかった入力は開き直しても残り別の人には出ない() async {
        let defaults = defaults()
        let http = DemoFieldHTTP()
        let first = WorkReportModel(client: client(http), user: "u", defaults: defaults)
        await first.start()
        first.form.amounts["gross_sales::"] = "5000"

        let again = WorkReportModel(client: client(http), user: "u", defaults: defaults)
        await again.start()
        #expect(again.form.amounts["gross_sales::"] == "5000")

        let other = WorkReportModel(client: client(http), user: "v", defaults: defaults)
        await other.start()
        #expect(other.form.amounts.isEmpty)

        ReportDraftStore.clearAll(defaults)
        let cleared = WorkReportModel(client: client(http), user: "u", defaults: defaults)
        await cleared.start()
        #expect(cleared.form.amounts.isEmpty)
    }

    private func entry(version: Int, sales: Int) -> String {
        """
        {"template":{"key":"daily","name":"日報","currency":"JPY","attachmentsRequired":false,
          "items":[{"measureKey":"gross_sales","label":"売上","required":true}]},
         "report":{"report":{"id":"r","status":"draft","version":\(version),"revisions":[],
          "draft":{"attachments":[],"measures":{"currency":"JPY","grossSalesMinor":\(sales),"discountMinor":0,
          "refundMinor":0,"payments":[],"taxLines":[]}}}}}
        """
    }

    private func sharedReport() -> StubHTTP {
        let http = StubHTTP()
        http.bodies[WorkReportModel.path + "/sites"] = """
        {"sites":[{"id":"s","name":"本店","currentBusinessDate":"2026-03-15","templates":[{"key":"daily","name":"日報",
          "currency":"JPY","attachmentsRequired":false,"items":[]}]}]}
        """
        http.bodies[WorkReportModel.path + "/entry"] = entry(version: 1, sales: 1000)
        return http
    }

    @Test func ほかの人が更新しても自分の入力は消さずに選ばせる() async {
        let http = sharedReport(), defaults = defaults()
        let model = WorkReportModel(client: client(http), user: "u", defaults: defaults)
        await model.start()
        model.form.amounts["gross_sales::"] = "5000"
        http.failures[WorkReportModel.path] = .http(409)
        http.bodies[WorkReportModel.path + "/entry"] = entry(version: 2, sales: 3000)
        await model.save(submit: false)
        #expect(model.conflict)
        #expect(model.form.amounts["gross_sales::"] == "5000")

        // 開き直しても、入力と確認は残る。
        let again = WorkReportModel(client: client(http), user: "u", defaults: defaults)
        await again.start()
        #expect(again.conflict)
        #expect(again.form.amounts["gross_sales::"] == "5000")
        again.useSaved()
        #expect(!again.conflict)
        #expect(again.form.amounts["gross_sales::"] == "3000")
    }

    @Test func 数字として読めない入力は下書きでも送らず残す() async {
        let http = sharedReport()
        let model = WorkReportModel(client: client(http), user: "u", defaults: defaults())
        await model.start()
        model.form.amounts["gross_sales::"] = "1.5"
        await model.save(submit: false)
        #expect(model.failure == "売上は整数で入力してください。")
        #expect(model.form.amounts["gross_sales::"] == "1.5")
        #expect(!http.requests.contains { $0.method == "POST" })
    }
}
