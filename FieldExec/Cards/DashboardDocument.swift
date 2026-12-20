import Foundation

/// Web と iPhone で同じ書き出し API を使う。金額・率を文字列にすると Excel で計算できない。
struct DashboardDocument: Encodable, Sendable {
    static let path = "/v1/field/me/executive-dashboards/export"
    let format: String
    let title: String
    let subtitle: String
    let businessDate: String
    let sections: [DashboardSection]
}

struct DashboardSection: Encodable, Equatable, Sendable {
    let title: String
    let when: String
    var lines: [String] = []
    var columns: [String] = []
    var rows: [DashboardRow] = []
    var problem: CardProblem?
    private enum CodingKeys: CodingKey { case title, when, lines, columns, rows }
}

struct DashboardRow: Encodable, Equatable, Sendable {
    let cells: [DashboardCell]
    var emphasis = false
    var target: WorkReportTarget?
    // 店舗の識別子は、入力画面に移るときだけ必要。
    private enum CodingKeys: CodingKey { case cells, emphasis }
}

enum DashboardCell: Encodable, Equatable, Sendable {
    case text(String)
    case amount(Int?, signed: Bool = false)
    case rate(Int?)
    case points(Int?)

    private enum CodingKeys: CodingKey { case kind, text, value, signed, bp }

    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .text(string):
            try box.encode("text", forKey: .kind)
            try box.encode(string, forKey: .text)
        case let .amount(value, signed):
            try box.encode("amount", forKey: .kind)
            try box.encode(value, forKey: .value)
            try box.encode(signed, forKey: .signed)
        case let .rate(bp):
            try box.encode("rate", forKey: .kind)
            try box.encode(bp, forKey: .bp)
        case let .points(bp):
            try box.encode("points", forKey: .kind)
            try box.encode(bp, forKey: .bp)
        }
    }

    var display: String {
        switch self {
        case let .text(text): return text
        case let .amount(value?, signed):
            return (signed && value > 0 ? "+" : "") + InsightFormat.count(value)
        case let .rate(bp?): return InsightFormat.rate(bp)
        case let .points(bp?): return InsightFormat.points(bp)
        default: return "未入力"
        }
    }
}

extension ExecutiveCardID {
    func periodLabel(day: String, scoped: Bool) -> String {
        switch ExecutiveCardLoader.source(of: self) {
        case .storePl, .dailyFlash:
            return self == .daySales ? day : "月初から\(day)まで"
        default:
            return (scoped ? "会社全体・" : "") + definition.when
        }
    }
}

extension DashboardSnapshot {
    func document(format: ReportFormat) -> DashboardDocument {
        var sections: [DashboardSection] = []
        var numbers = DashboardSection(title: "数字", when: "", columns: ["項目", "いつ", "数字", "補足"])
        func closeNumbers() {
            guard !numbers.rows.isEmpty else { return }
            sections.append(numbers)
            numbers.rows = []
        }
        for card in dashboard.cards {
            if let id = card.cardID, let row = numberRow(id) {
                numbers.rows.append(row)
                continue
            }
            closeNumbers()
            if let id = card.cardID {
                sections.append(section(id))
            } else if let table = tables[card.key] {
                sections.append(table)
            } else {
                sections.append(.init(title: card.title, when: "", lines: ["このカードは Web 版で見てください。"]))
            }
        }
        closeNumbers()
        return DashboardDocument(
            format: format.rawValue, title: dashboard.name,
            subtitle: "\(businessDate) ・ \(Formatters.readAt(readAt, timeZone: FieldDay.timeZone))",
            businessDate: businessDate, sections: sections
        )
    }

    private func numberRow(_ id: ExecutiveCardID) -> DashboardRow? {
        let card = id.definition
        let timing = id.periodLabel(day: businessDate, scoped: !dashboard.siteIds.isEmpty)
        func row(_ value: DashboardCell, _ note: String? = nil) -> DashboardRow {
            .init(cells: [.text(card.title), .text(timing), value, .text(note ?? "")])
        }
        switch values[id] {
        case .number(let metric, let note):
            if metric.forbidden { return row(.text("見る権限がありません")) }
            if let error = metric.error { return row(.text("—"), error) }
            if card.currency, let value = metric.value, let amount = Int(exactly: value) {
                return row(.amount(amount), note)
            }
            return row(.text(Formatters.metric(metric, currency: card.currency, unit: card.unit)), note)
        case .tile(let tile, let problem):
            if let problem { return row(.text("—"), problem.message) }
            let note = [tile?.note, tile?.coverage].compactMap { $0 }.joined(separator: "　")
            return row(.text(tile?.value ?? "—"), note)
        default:
            return nil
        }
    }

    private func section(_ id: ExecutiveCardID) -> DashboardSection {
        let timing = id.periodLabel(day: businessDate, scoped: !dashboard.siteIds.isEmpty)
        var result = DashboardSection(title: id.definition.title, when: timing)
        switch values[id] {
        case let .stores(rows, error, forbidden):
            if forbidden { result.lines = [CardProblem.forbidden.message] }
            else if let error { result.lines = [error] }
            else {
                result.columns = ["店舗", "累計売上"]
                result.rows = rows.map {
                    .init(cells: [.text($0.name), .amount($0.netSales.flatMap { Int(exactly: $0) })])
                }
            }
        case let .report(report?, _):
            guard !report.sites.isEmpty else {
                result.lines = ["対象の店舗がありません。"]
                return result
            }
            switch id {
            case .headline:
                let headline = StoreInsights.headline(report)
                result.lines = [headline.verdict] + headline.lines
            case .storeAlerts:
                let alerts = StoreInsights.alerts(report)
                let unknown = StoreInsights.partlyJudgedStores(report)
                result.lines = ["\(alerts.count) 店 / \(report.sites.count) 店"]
                if unknown > 0 { result.lines.append("\(unknown) 店は予算・FL比率・利益の一部が未入力です。") }
                if !alerts.isEmpty {
                    result.columns = ["店舗", "気をつけること"]
                    result.rows = alerts.map { .init(cells: [.text($0.site.siteName), .text($0.reasons.joined(separator: "、"))]) }
                }
            case .salesTrend:
                result.columns = ["日付", "売上", "予算", "予算との差", "注記"]
                result.rows = (report.daily ?? []).map { day in
                    let comparable = day.missingSites == 0 && day.missingBudgetSites == 0
                    let diff = comparable ? day.sales.flatMap { sales in day.budget.map { sales - $0 } } : nil
                    let notes = [(day.missingSites ?? 0) > 0 ? "売上未入力あり" : nil,
                                 (day.missingBudgetSites ?? 0) > 0 ? "予算未入力あり" : nil]
                    return .init(cells: [.text(day.date), .amount(day.sales), .amount(day.budget),
                                         .amount(diff, signed: true), .text(notes.compactMap { $0 }.joined(separator: "・"))])
                }
            default:
                var ranked = report
                ranked.sites = StoreRanking.sales.sorted(report.sites)
                result = DashboardTable.overview.section(report: ranked, when: timing, title: id.definition.title)
            }
        case .report(nil, let problem):
            result.lines = [problem?.message ?? "数字を読めませんでした。"]
        default:
            result.lines = ["数字を読めませんでした。"]
        }
        return result
    }
}

extension CardProblem {
    var message: String {
        switch self {
        case .forbidden: "この数字を見る権限がありません。"
        case .failed(let reason): reason
        }
    }
}
