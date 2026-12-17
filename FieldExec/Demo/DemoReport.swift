import UIKit

/// 見本のレポート。店名と数字はすべて架空のもの。
enum DemoReport {
    private static let title = "店舗別日次PL（見本）"
    private static let stores = [("駅前店", 182_000), ("本店", 236_000), ("商店街店", 94_000)]

    static func answer(_ query: [URLQueryItem]) throws -> Data {
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        guard let ymd = value("businessDate"), let date = FieldDay.date(ymd: ymd) else {
            throw FieldAPIError.http(400)
        }
        switch value("format") {
        case ReportFormat.pdf.rawValue: return pdf(date)
        case ReportFormat.xlsx.rawValue:
            guard let url = Bundle.main.url(forResource: "sample-report", withExtension: "xlsx") else {
                throw FieldAPIError.http(404)
            }
            return try Data(contentsOf: url)
        default: return try json(date)
        }
    }

    private static func sales(_ date: Date) -> [Int] {
        let day = FieldDay.calendar.component(.day, from: date)
        return stores.enumerated().map { index, store in store.1 + (day * 7 + index * 5) % 11 * 6_400 }
    }

    private static func json(_ date: Date) throws -> Data {
        let last = FieldDay.calendar.component(.day, from: date)
        let daily: [[String: Any]] = (1...last).map { day in
            let current = FieldDay.adding(days: day - last, to: date)
            // 12 日は、売上を入れ忘れた日の見本。
            return [
                "date": FieldDay.ymd(current),
                "sales": day == 12 ? NSNull() : sales(current).reduce(0, +) as Any,
                "missingSites": day == 12 ? stores.count : 0,
            ]
        }
        return try JSONSerialization.data(withJSONObject: [
            "title": title, "businessDate": FieldDay.ymd(date),
            "sites": stores.map { ["siteName": $0.0] }, "daily": daily,
        ] as [String: Any])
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
