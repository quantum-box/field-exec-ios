import Foundation

extension DashboardTable {
    /// Web の店舗別 PL と共通の列。保存された表では、管理者が付けた見出しと順序をそのまま使う。
    private static func columns(_ definitions: [(String, String)]) -> [DashboardColumn] {
        definitions.map { DashboardColumn(key: $0.0, label: $0.1) }
    }

    static let overview = Self(id: "store-pl", title: "店舗別の日次PL", columns: columns([
        ("mtdSales", "累計売上"), ("mtdDiff", "予算との差"), ("lastYearMtdRatio", "前年比"),
        ("flActual", "FL比率"), ("profit", "利益"),
    ]))

    private static func costs(_ key: String, _ title: String, _ cost: String) -> [DashboardColumn] {
        columns([("\(key)Target", "\(title) 設定"), ("\(key)Actual", "\(title) 実績"),
                 ("\(key)Diff", "\(title) 差"), ("\(key)Cost", cost)])
    }

    static let presets = [
        overview,
        Self(id: "store-sales-table", title: "売上管理の表", columns: columns([
            ("dayBudget", "当日予算"), ("daySales", "当日売上"), ("dayDiff", "1日差"),
            ("mtdBudget", "予算累計"), ("mtdSales", "累計売上"), ("mtdDiff", "予算累計差"),
            ("pace", "ペース"), ("lastYearMtdSales", "前年売上累計"),
            ("lastYearMtdDiff", "前年差"), ("lastYearMtdRatio", "前年比"),
        ])),
        Self(id: "store-fl-table", title: "FL管理の表",
             columns: costs("labor", "人件費", "人件費") + costs("food", "食材", "食材仕入")
                + costs("liquor", "酒", "酒仕入") + costs("fl", "FL", "FL合計")),
        Self(id: "store-profit-table", title: "前年比・利益の表", columns: columns([
            ("monthBudget", "予算月売上"), ("pace", "ペース"), ("budgetAchievement", "達成"),
            ("profitTarget", "利益目標"), ("profit", "売上利益"), ("profitAchievement", "利益の達成"),
            ("profitRate", "利益率"), ("lastYearMonthSales", "前年同月"), ("lastYearMonthDiff", "前年差"),
        ])),
    ]

    func section(report: StoreDailyPl, when: String, title: String? = nil) -> DashboardSection {
        var section = DashboardSection(title: title ?? self.title, when: when)
        guard !report.sites.isEmpty else {
            section.lines = ["対象の店舗がありません。"]
            return section
        }
        let overview = id == Self.overview.id
        let notes = report.sites.map { site -> String in
            guard !overview else { return "" }
            return columns.compactMap { column -> String? in
                switch site.sources?[column.key] {
                case "carried": return "\(column.label)は前日から引継ぎ"
                case "combined": return "\(column.label)は累計に加算"
                case "import", "manual": return "\(column.label)は手入力・取込"
                default: return nil
                }
            }.joined(separator: "・")
        }
        let noted = notes.contains { !$0.isEmpty }
        section.columns = ["店舗"] + columns.map(\.label) + (noted ? ["注記"] : [])
        func row(_ name: String, cells: [DashboardCell], note: String = "", total: Bool = false) -> DashboardRow {
            .init(cells: [.text(name)] + cells + (noted ? [.text(String(note.prefix(200)))] : []), emphasis: total)
        }
        for (site, note) in zip(report.sites, notes) {
            let figures = StoreDailyPl.Total(sales: site.sales, fl: site.fl, profit: site.profit)
            section.rows.append(row(site.siteName, cells: columns.map { $0.cell(figures) }, note: note))
        }
        if var totals = report.total {
            let summed = columns.map { !overview && $0.isCostRate ? DashboardCell.text("") : $0.cell(totals) }
            section.rows.append(row("合計", cells: summed, total: true))
            if !overview && columns.contains(where: \.isCostRate) {
                totals.fl = report.average
                let averages = columns.map { $0.costKey == nil ? DashboardCell.text("") : $0.cell(totals) }
                section.rows.append(row("平均", cells: averages, total: true))
            }
        }
        if !overview, report.wholeCompany == true, columns.contains(where: { $0.key == "profit" }) {
            func company(_ amount: Int?) -> [DashboardCell] {
                columns.map { $0.key == "profit" ? .amount(amount) : .text("") }
            }
            for line in report.lines ?? [] {
                section.rows.append(row(line.label, cells: company(line.amount)))
            }
            section.rows.append(row("キャッシュフロー", cells: company(report.cashFlow), total: true))
        }
        return section
    }
}

private extension DashboardColumn {
    var costKey: String? { ["labor", "food", "liquor", "fl"].first { key.hasPrefix($0) } }
    var isCostRate: Bool { costKey != nil && !key.hasSuffix("Cost") }

    func cell(_ site: StoreDailyPl.Total) -> DashboardCell {
        let sales = site.sales
        let profit = site.profit
        switch key {
        case "dayBudget": return .amount(sales?.dayBudget)
        case "daySales": return .amount(sales?.daySales)
        case "dayDiff": return .amount(sales?.dayDiff, signed: true)
        case "mtdBudget": return .amount(sales?.mtdBudget)
        case "mtdSales": return .amount(sales?.mtdSales)
        case "mtdDiff": return .amount(sales?.mtdDiff, signed: true)
        case "pace": return .amount(profit?.pace ?? sales?.pace)
        case "lastYearMtdSales": return .amount(sales?.lastYearMtd)
        case "lastYearMtdDiff": return .amount(sales?.lastYearDiff, signed: true)
        case "lastYearMtdRatio": return .rate(sales?.lastYearRatioBp)
        case "monthBudget": return .amount(profit?.monthBudget)
        case "budgetAchievement": return .rate(profit?.budgetAchievementBp)
        case "profitTarget": return .amount(profit?.profitTarget)
        case "profit": return .amount(profit?.profit)
        case "profitAchievement": return .rate(profit?.profitAchievementBp)
        case "profitRate": return .rate(profit?.profitRateBp)
        case "lastYearMonthSales": return .amount(profit?.lastYearMonth)
        case "lastYearMonthDiff": return .amount(profit?.lastYearMonthDiff, signed: true)
        default:
            let ratio: StoreDailyPl.Ratio?
            switch costKey {
            case "labor": ratio = site.fl?.labor
            case "food": ratio = site.fl?.food
            case "liquor": ratio = site.fl?.liquor
            case "fl": ratio = site.fl?.total
            default: return .text("未対応")
            }
            if key.hasSuffix("Target") { return .rate(ratio?.targetBp) }
            if key.hasSuffix("Actual") { return .rate(ratio?.actualBp) }
            if key.hasSuffix("Diff") { return .points(ratio?.diffBp) }
            if key.hasSuffix("Cost") { return .amount(ratio?.cost) }
            return .text("未対応")
        }
    }
}
