import Foundation
import Observation
import PDFKit

/// レポートの形。API の `format` と、開くときのファイルの種類になる。
enum ReportFormat: String, Sendable {
    case pdf
    case xlsx

    /// 認証ページなどの 200 応答や不完全なファイルで空のプレビューを開かない。
    func canPreview(_ data: Data) -> Bool {
        switch self {
        case .pdf:
            return data.starts(with: "%PDF-".utf8) && (PDFDocument(data: data)?.pageCount ?? 0) > 0
        case .xlsx:
            // ZIP のファイル名は圧縮されない。ワークブック本体と末尾のディレクトリを確認する。
            return data.starts(with: [80, 75, 3, 4]) &&
                data.range(of: Data("xl/workbook.xml".utf8)) != nil &&
                data.range(of: Data([80, 75, 5, 6]), options: .backwards) != nil
        }
    }
}

/// 1 日分のレポート。一覧の 1 行。
struct ReportDay: Equatable, Hashable, Identifiable, Sendable {
    /// 「2026-03-15」
    let ymd: String
    /// その日の売上（円）。まだ入っていなければ nil。
    let sales: Int?
    /// 月末だけを並べる一覧の 1 行。月の名前で出し、売上は出さない。
    var monthly = false

    var id: String { ymd }
    var label: String {
        guard let date = FieldDay.date(ymd: ymd) else { return ymd }
        return monthly ? ReportMonth(containing: date).label : FieldDay.label(date)
    }
}

/// 一覧に出す月。
struct ReportMonth: Equatable, Sendable {
    let year: Int
    let month: Int

    init(containing date: Date) {
        let parts = FieldDay.calendar.dateComponents([.year, .month], from: date)
        year = parts.year ?? 0
        month = parts.month ?? 0
    }

    var label: String { "\(year)年\(month)月" }

    /// この月の最後の日。
    var monthEnd: Date { FieldDay.adding(days: -1, to: adding(months: 1).firstDay) }

    private var firstDay: Date {
        FieldDay.calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? .distantPast
    }

    func adding(months: Int) -> ReportMonth {
        ReportMonth(containing: FieldDay.calendar.date(byAdding: .month, value: months, to: firstDay) ?? firstDay)
    }

    /// この月で一番新しい、終わった日。今月なら昨日、前の月なら月末。
    func lastDay(now: Date) -> Date {
        let monthEnd = FieldDay.adding(days: -1, to: adding(months: 1).firstDay)
        return min(monthEnd, Self.yesterday(now))
    }

    /// 新しい日から順に並べた、終わった日。
    func days(now: Date) -> [String] {
        let last = FieldDay.calendar.component(.day, from: lastDay(now: now))
        return (1...last).reversed().map { String(format: "%04d-%02d-%02d", year, month, $0) }
    }

    static func yesterday(_ now: Date) -> Date {
        FieldDay.adding(days: -1, to: FieldDay.calendar.startOfDay(for: now))
    }

    /// 開いたときの月。1 日は、昨日のある前の月を出す。
    static func latest(now: Date) -> ReportMonth { ReportMonth(containing: yesterday(now)) }

    /// 締めた（終わった）一番新しい月。今月の前の月。
    static func closed(now: Date) -> ReportMonth { ReportMonth(containing: now).adding(months: -1) }

    /// この月から前へ 12 か月分の月末。新しい月から順に。
    func monthEnds() -> [String] {
        (0..<12).map { FieldDay.ymd(adding(months: -$0).monthEnd) }
    }
}

/// 全店 PL の許可とカードの許可を分けたまま、同じダッシュボードから開く。
struct DashboardAccess: Hashable, Sendable {
    var cards = false
    var reports = false
    var submitReports = false
}

struct ReportSource: Equatable, Hashable, Identifiable, Sendable {
    let dashboardId: String?
    let name: String
    var dates: ReportDates = .daily
    var openOn: ReportOpenOn = .yesterday
    /// 共有された配置。旧レポートだけが許可されていれば、従来どおりサーバーが表だけを書き出す。
    var layout: ExecutiveDashboard?
    enum Output: Sendable { case primary, allCards, tables }
    var output: Output = .primary
    var dashboard: ExecutiveDashboard? { output == .tables ? nil : layout }
    var workbook: DashboardWorkbook.Reference? { output == .primary ? dashboard?.workbook : nil }

    var allCards: Self {
        var source = self
        source.output = .allCards
        return source
    }

    var tableSource: Self {
        var source = self
        source.output = .tables
        return source
    }

    func isAvailable(in sources: [ReportSource]) -> Bool {
        if sources.contains(self) { return true }
        if output == .allCards {
            return sources.contains { $0.workbook != nil && $0.allCards == self }
        }
        // 表だけの経路も元の店舗・列・共有設定と比較する。全店の PL があるときだけ許可される。
        return output == .tables && sources.contains(.whole) &&
            sources.contains { $0.layout?.hasTables == true && $0.tableSource == self }
    }

    var id: String { dashboardId ?? "store-daily-pl" }
    static let whole = ReportSource(dashboardId: nil, name: "店舗別の日次PL")
    var query: [(String, String)] {
        guard let dashboardId else { return [] }
        var query = [("dashboardId", dashboardId)]
        if let sites = layout?.siteIds, !sites.isEmpty { query.append(("siteIds", sites.joined(separator: ","))) }
        return query
    }

    static func list(_ dashboards: [ExecutiveDashboard], access: DashboardAccess) -> [ReportSource] {
        let shared: [ReportSource] = dashboards.compactMap { dashboard in
            guard access.cards || (access.reports && dashboard.hasTables) else { return nil }
            return ReportSource(dashboardId: dashboard.id, name: dashboard.name, dates: dashboard.reportDates,
                                openOn: dashboard.openOn, layout: dashboard, output: access.cards ? .primary : .tables)
        }
        return shared + (access.reports ? [.whole] : [])
    }

    func today(now: Date = Date()) -> ReportDay {
        ReportDay(ymd: FieldDay.ymd(now), sales: nil)
    }
}

enum ReportProblem: Error, Equatable, Sendable {
    case unavailableFile
    case workbook(String)
    case changed
    case forbidden
    case noStores
    case failed

    init(_ error: Error) {
        if let problem = error as? Self { self = problem }
        else if let reason = error as? FieldValidationError { self = .workbook(reason.message) }
        else { self = error as? FieldAPIError == .forbidden ? .forbidden : .failed }
    }

    var message: String {
        switch self {
        case .unavailableFile: "ファイルを開けませんでした。もう一度読み込んでください。"
        case .workbook(let message): message
        case .changed: "共有設定が変わりました。ダッシュボードに戻り、下に引いて読み直してください。"
        case .forbidden: "この報告を見る権限がありません。管理者に閲覧範囲を確認してください。"
        case .noStores: "お店がまだ登録されていません。登録すると、ここに店舗別の日次PLが並びます。"
        case .failed: "読み込めませんでした。電波の良い所でもう一度お試しください。"
        }
    }
}

/// 1 か月分の日付（月末だけなら 12 か月分の月末）を並べ、押した日の PDF・Excel を読む。
@MainActor
@Observable
final class ReportsModel {
    enum Load: Equatable {
        case loading
        case problem(ReportProblem)
        case ready([ReportDay])
    }

    nonisolated static let path = "/v1/erp/master-control/organization/reports/store-daily-pl"

    private(set) var load: Load = .loading
    private(set) var title: String
    private(set) var month: ReportMonth
    let client: FeatureClient
    let source: ReportSource
    private let now: () -> Date

    init(client: FeatureClient, source: ReportSource = .whole, now: @escaping () -> Date = Date.init) {
        self.client = client
        self.source = source
        self.now = now
        title = source.name
        month = Self.first(source, now: now())
    }

    /// 開いたときの月。月末だけなら締めた月、前の月から開くなら締めた前の月。
    private static func first(_ source: ReportSource, now: Date) -> ReportMonth {
        if source.dates == .monthEnd || source.openOn == .lastMonthEnd { return .closed(now: now) }
        return .latest(now: now)
    }

    /// 前後に送る幅。月末だけなら 12 か月ずつ。
    private var step: Int { source.dates == .monthEnd ? 12 : 1 }

    var hasNextMonth: Bool {
        month != (source.dates == .monthEnd ? .closed(now: now()) : .latest(now: now()))
    }

    /// 上に出す期間。月末だけなら「2025年12月〜2026年11月」。
    var periodLabel: String {
        source.dates == .monthEnd ? "\(month.adding(months: -11).label)〜\(month.label)" : month.label
    }

    func show(monthsFromCurrent offset: Int) async {
        guard offset < 0 || hasNextMonth else { return }
        month = month.adding(months: offset * step)
        load = .loading
        await refresh()
    }

    func refresh() async {
        struct Report: Decodable {
            struct Site: Decodable {}
            struct Day: Decodable {
                let date: String
                let sales: Int?
            }
            let title: String
            let sites: [Site]
            let daily: [Day]?
        }
        let wanted = month
        let now = now()
        do {
            let monthly = source.dates == .monthEnd
            if source.dashboard != nil {
                // 日報だけの履歴には日次 PL の権限を求めない。数字は日付を選んだときに読む。
                let dates = monthly ? wanted.monthEnds() : wanted.days(now: now)
                load = .ready(dates.map { ReportDay(ymd: $0, sales: nil, monthly: monthly) })
                return
            }
            let asked = monthly ? wanted.monthEnd : wanted.lastDay(now: now)
            let report = try await client.get(Report.self, Self.path, [
                ("businessDate", FieldDay.ymd(asked)),
            ] + source.query)
            // 待っている間に月を変えていたら、古い月の答えは捨てる。
            guard wanted == month else { return }
            // ダッシュボードは、管理者が付けた名前のまま出す。
            if source.dashboardId == nil { title = report.title.nilIfEmpty ?? title }
            guard !report.sites.isEmpty else {
                load = .problem(.noStores)
                return
            }
            if monthly {
                load = .ready(wanted.monthEnds().map { ReportDay(ymd: $0, sales: nil, monthly: true) })
                return
            }
            let sales = Dictionary((report.daily ?? []).map { ($0.date, $0.sales) }, uniquingKeysWith: { $1 })
            load = .ready(wanted.days(now: now).map { ReportDay(ymd: $0, sales: sales[$0] ?? nil) })
        } catch FieldAPIError.unauthorized {
            client.onSessionExpired()
        } catch {
            guard wanted == month else { return }
            let problem = ReportProblem(error)
            if case .ready = load, problem == .failed { return }
            load = .problem(problem)
        }
    }
}

/// 1 日分のレポートのファイル。PDF は開いたときに、Excel は頼まれたときに読む。
@MainActor
@Observable
final class ReportFileModel {
    enum Load: Equatable {
        case loading
        case problem(ReportProblem)
        case ready(URL)
    }

    private(set) var pdf: Load = .loading
    private(set) var readingExcel = false
    var excel: URL?
    var excelFailure: String?

    private let client: FeatureClient
    private let files: ReportFiles
    private let day: ReportDay
    private let source: ReportSource
    private let onDashboardRead: (DashboardSnapshot) -> Void
    private let onWorkbookOpened: () -> Void

    init(client: FeatureClient, day: ReportDay, source: ReportSource = .whole, files: ReportFiles = .shared,
         onDashboardRead: @escaping (DashboardSnapshot) -> Void = { _ in },
         onWorkbookOpened: @escaping () -> Void = {}) {
        self.client = client
        self.day = day
        self.source = source
        self.files = files
        self.onDashboardRead = onDashboardRead
        self.onWorkbookOpened = onWorkbookOpened
    }

    func readPDF() async {
        pdf = .loading
        do {
            pdf = .ready(try await read(.pdf))
        } catch is CancellationError {
            // 画面を離れたあとに届いた。
        } catch FieldAPIError.unauthorized {
            client.onSessionExpired()
        } catch {
            pdf = .problem(ReportProblem(error))
        }
    }

    func openExcel() async {
        guard !readingExcel else { return }
        excelFailure = nil
        readingExcel = true
        defer { readingExcel = false }
        do {
            excel = try await read(.xlsx)
        } catch is CancellationError {
            // 画面を離れたあとに届いた。
        } catch FieldAPIError.unauthorized {
            client.onSessionExpired()
        } catch {
            excelFailure = ReportProblem(error).message
        }
    }

    private func read(_ format: ReportFormat) async throws -> URL {
        let visit = files.visit
        let data: Data
        if let dashboard = source.dashboard {
            guard let date = FieldDay.date(ymd: day.ymd), FieldDay.ymd(date) == day.ymd else {
                throw FieldAPIError.invalidResponse
            }
            // 前に開いたままの配置で、共有解除や店舗の変更を見落とさない。
            let shared = try await FieldAPI(http: client.http).listMyDashboards(tenant: client.tenant)
            guard shared.contains(dashboard) else { throw ReportProblem.changed }
            try Task.checkCancellation()
            guard visit == files.visit else { throw CancellationError() }
            if let workbook = source.workbook {
                let input = WorkbookExport(dashboardId: dashboard.id, revision: workbook.revision,
                                           businessDate: day.ymd, format: format.rawValue, siteIds: dashboard.siteIds)
                do {
                    data = try await client.send("POST", DashboardWorkbook.path + "/export", body: input,
                                                 accept: "*/*", showsValidationErrors: true)
                } catch FieldAPIError.http(404), FieldAPIError.http(409) {
                    throw ReportProblem.changed
                }
            } else {
                // 「昨日まで」を表示中でも、タップした報告の日付・店舗で読み直す。
                let snapshot = await DashboardSnapshot.read(dashboard, day: date, http: client.http, tenant: client.tenant)
                try Task.checkCancellation()
                guard visit == files.visit else { throw CancellationError() }
                onDashboardRead(snapshot)
                try snapshot.checkForExport()
                data = try await client.send("POST", DashboardDocument.path,
                                             body: snapshot.document(format: format), accept: "*/*")
            }
        } else {
            data = try await client.file(ReportsModel.path, [
                ("businessDate", day.ymd), ("format", format.rawValue),
            ] + source.query)
        }
        try Task.checkCancellation()
        // 待っている間に片付けていたら、届いたファイルを端末に置かない。
        guard visit == files.visit else { throw CancellationError() }
        guard format.canPreview(data) else { throw ReportProblem.unavailableFile }
        let file = try files.save(data, name: "\(Self.fileName(source.name))_\(day.ymd).\(format.rawValue)")
        if source.workbook != nil { onWorkbookOpened() }
        return file
    }

    /// ファイル名に使えない文字を外す。
    static func fileName(_ name: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?*\"<>|").union(.controlCharacters)
        let cleaned = name.components(separatedBy: bad).joined().trimmingCharacters(in: .whitespaces)
        return cleaned.isEmpty ? "レポート" : cleaned
    }
}

/// 共有や Excel に渡すための置き場所。会社の数字なので端末のロック中は読めないようにし、
/// 一覧に戻ったとき・会社を替えたとき・サインアウトしたときに消す。
@MainActor
final class ReportFiles {
    static let shared = ReportFiles()

    let root: URL
    /// 片付けるたびに変わる。読み始めたときと違えば、その読み込みはもう要らない。
    private(set) var visit = 0

    init(root: URL = .temporaryDirectory.appending(path: "reports", directoryHint: .isDirectory)) {
        self.root = root
    }

    func save(_ data: Data, name: String) throws -> URL {
        // 同じ日を開き直しても、前に共有したファイルを書き換えない。
        let folder = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    func clear() {
        visit += 1
        try? FileManager.default.removeItem(at: root)
    }
}
