import UIKit

/// 見本のレポート。店名と数字はすべて架空のもの。
enum DemoReport {
    private static let title = "店舗別日次PL（見本）"
    private static let stores = [("駅前店", 182_000), ("本店", 236_000), ("商店街店", 94_000)]

    static let mainStoreSales = 183_500

    static func flash(_ query: [URLQueryItem]) throws -> Data {
        let siteIds = query.first { $0.name == "siteIds" }?.value?.split(separator: ",").map(String.init) ?? []
        let indices = selected(siteIds)
        let sales = [4_210_000, 5_380_000, 2_140_000]
        var rows: [[String: Any]] = indices.map {
            ["kind": "site", "label": stores[$0].0, "mtdNetSales": sales[$0]]
        }
        rows.append(["kind": "total", "label": "合計", "mtdNetSales": indices.reduce(0) { $0 + sales[$1] }])
        return try JSONSerialization.data(withJSONObject: ["report": [:], "rows": rows] as [String: Any])
    }

    private static func selected(_ ids: [String]) -> [Int] {
        stores.indices.filter { ids.isEmpty || ids.contains("s\($0 + 1)") }
    }

    static func answer(_ query: [URLQueryItem], dashboard: DashboardDraft? = nil) throws -> Data {
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        guard let ymd = value("businessDate"), let date = FieldDay.date(ymd: ymd) else {
            throw FieldAPIError.http(400)
        }
        let asked = value("siteIds")?.split(separator: ",").map(String.init) ?? []
        let permitted = dashboard?.siteIds ?? []
        guard permitted.isEmpty || Set(asked).isSubset(of: permitted) else { throw FieldAPIError.forbidden }
        let indices = selected(asked.isEmpty ? permitted : asked)
        if let dashboard, let format = value("format") {
            let data = try json(date, indices: indices)
            let report = try FieldJSON.decode(StoreDailyPl.self, from: data)
            let sections = dashboard.layout.compactMap { card -> DashboardSection? in
                if case .table(let table) = card { return table.section(report: report, when: ymd) }
                return nil
            }
            let document = DashboardDocument(format: format, title: dashboard.name, subtitle: ymd,
                                             businessDate: ymd, sections: sections)
            return try DemoDashboardFile.answer(JSONEncoder().encode(document))
        }
        switch value("format") {
        case ReportFormat.pdf.rawValue: return pdf(date)
        case ReportFormat.xlsx.rawValue:
            guard let url = Bundle.main.url(forResource: "sample-report", withExtension: "xlsx") else {
                throw FieldAPIError.http(404)
            }
            return try Data(contentsOf: url)
        default: return try json(date, indices: indices)
        }
    }

    private static func sales(_ date: Date) -> [Int] {
        let day = FieldDay.calendar.component(.day, from: date)
        return stores.enumerated().map { index, store in
            index == 1 ? mainStoreSales : store.1 + (day * 7 + index * 5) % 11 * 6_400
        }
    }

    private static func json(_ date: Date, indices: [Int]) throws -> Data {
        guard !indices.isEmpty else {
            return try JSONSerialization.data(withJSONObject: [
                "title": title, "businessDate": FieldDay.ymd(date), "sites": [], "daily": [],
            ] as [String: Any])
        }
        let last = FieldDay.calendar.component(.day, from: date)
        let daily: [[String: Any]] = (1...last).map { day in
            let current = FieldDay.adding(days: day - last, to: date)
            let values = sales(current)
            // 12 日は、売上を入れ忘れた日の見本。
            return [
                "date": FieldDay.ymd(current),
                "sales": day == 12 ? NSNull() : indices.reduce(0) { $0 + values[$1] } as Any,
                "missingSites": day == 12 ? indices.count : 0,
            ]
        }
        let sold = sales(date)
        let sites: [[String: Any]] = indices.map { index in
            var site = figures(name: stores[index].0, code: "S\(index + 1)", daySales: sold[index], day: last, scale: 1)
            site["siteId"] = "s\(index + 1)"
            return site
        }
        let dayTotal = indices.reduce(0) { $0 + sold[$1] }
        var total = figures(name: "合計", code: "", daySales: dayTotal, day: last, scale: indices.count)
        total.removeValue(forKey: "siteName")
        return try JSONSerialization.data(withJSONObject: [
            "title": title, "businessDate": FieldDay.ymd(date),
            "sites": sites, "total": total, "daily": daily, "wholeCompany": indices.count == stores.count,
            "notes": ["見本の数字です。会社名・店名・数字はすべて架空のものです。"],
        ] as [String: Any])
    }

    /// 1 店（または合計）の、PL 表の 3 つのまとまりの見本。
    private static func figures(name: String, code: String, daySales: Int, day: Int, scale: Int) -> [String: Any] {
        let dayBudget = 190_000 * scale
        let mtdSales = daySales * day - 38_000 * scale
        let mtdBudget = dayBudget * day
        let pace = mtdSales * 31 / max(day, 1)
        let profit = pace * 21 / 100
        func ratio(_ target: Int, _ actual: Int) -> [String: Any] {
            ["targetBp": target, "actualBp": actual, "diffBp": actual - target, "cost": mtdSales * actual / 10_000]
        }
        let labor = 2_700 + (name.count * 37) % 160 - 80
        let food = 3_000 + (name.count * 53) % 140 - 70
        var site: [String: Any] = [
            "siteName": name, "siteCode": code,
            "sales": [
                "dayBudget": dayBudget, "daySales": daySales, "dayDiff": daySales - dayBudget,
                "mtdBudget": mtdBudget, "mtdSales": mtdSales, "mtdDiff": mtdSales - mtdBudget,
                "pace": pace, "lastYearMtd": mtdSales * 100 / 104, "lastYearDiff": mtdSales - mtdSales * 100 / 104,
                "lastYearRatioBp": 10_400,
            ],
            "fl": [
                "labor": ratio(2_700, labor), "food": ratio(3_000, food),
                "liquor": ratio(300, 288), "total": ratio(6_000, labor + food + 288),
            ],
            "profit": [
                "monthBudget": dayBudget * 31, "pace": pace,
                "budgetAchievementBp": pace * 10_000 / (dayBudget * 31),
                "profitTarget": dayBudget * 31 * 23 / 100, "profit": profit,
                "profitAchievementBp": profit * 10_000 / (dayBudget * 31 * 23 / 100),
                "profitRateBp": 2_100, "lastYearMonth": pace * 100 / 104, "lastYearMonthDiff": pace - pace * 100 / 104,
            ],
        ]
        if name == "商店街店" { site["notes"] = ["人件費は前の週までの値です"] }
        return site
    }

    /// 本物と同じ A4 横。
    private static func pdf(_ date: Date) -> Data {
        let page = CGRect(x: 0, y: 0, width: 842, height: 595)
        let widths: [CGFloat] = [190, 140, 140, 140, 152]
        return UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            func draw(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat, size: CGFloat = 13, bold: Bool = false, right: Bool = false) {
                let style = NSMutableParagraphStyle()
                style.alignment = right ? .right : .left
                (text as NSString).draw(
                    in: CGRect(x: x, y: y, width: width, height: size * 1.6),
                    withAttributes: [
                        .font: bold ? UIFont.boldSystemFont(ofSize: size) : .systemFont(ofSize: size),
                        .foregroundColor: UIColor.black, .paragraphStyle: style,
                    ]
                )
            }
            func row(_ cells: [String], y: CGFloat, bold: Bool = false) {
                var x: CGFloat = 40
                for (index, cell) in cells.enumerated() {
                    draw(cell, x: x + 6, y: y + 5, width: widths[index] - 12, bold: bold, right: index > 0)
                    x += widths[index]
                }
                UIColor.lightGray.setFill()
                context.fill(CGRect(x: 40, y: y + 28, width: widths.reduce(0, +), height: 0.5))
            }
            func number(_ value: Int) -> String {
                value.formatted(.number.locale(Locale(identifier: "ja_JP")))
            }
            draw("\(title) \(FieldDay.label(date))", x: 40, y: 36, width: 760, size: 20, bold: true)
            draw("売上管理", x: 40, y: 80, width: 300, size: 15, bold: true)
            row(["店舗", "日予算", "日売上", "差", "達成率"], y: 108, bold: true)
            let sold = sales(date)
            let lines = zip(stores, sold).map { ($0.0, $0.1 + 20_000, $1) }
                + [("合計", stores.reduce(0) { $0 + $1.1 + 20_000 }, sold.reduce(0, +))]
            for (index, line) in lines.enumerated() {
                row([
                    line.0, number(line.1), number(line.2), number(line.2 - line.1),
                    Formatters.percent(Double(line.2) / Double(line.1) * 100),
                ], y: 137 + CGFloat(index) * 29, bold: line.0 == "合計")
            }
        }
    }
}
