import Foundation

/// 店舗別の日次PLと日次速報から、社長が見る「結論」を作る。Web 版の executive-insights と同じ作り方。
/// 数字は API が出したものをそのまま使い、比べる数字は両方がそろっているお店だけで出す。
/// 足りないお店の数は必ず添える。

/// 半分の幅のカードに出す数字。
struct Tile: Sendable, Equatable {
    var value: String
    /// 比べた結果（予算との差など）。
    var note: String?
    /// 悪いほう（予算割れ・使いすぎ）。
    var bad = false
    /// 一部のお店だけの数字のときの断り書き。
    var coverage: String?
}

/// 数字の見せ方。Web 版の store-daily-pl-format と同じ文字にする。
enum InsightFormat {
    static let noValue = "—"
    private static let locale = Locale(identifier: "ja_JP")

    static func count(_ value: Int) -> String {
        value.formatted(.number.locale(locale))
    }

    /// 「1,234円」。
    static func yen(_ value: Int?) -> String {
        guard let value else { return noValue }
        return "\(count(value))円"
    }

    /// 「+1,234円」。0 には符号を付けない。
    static func signedYen(_ value: Int?) -> String {
        guard let value else { return noValue }
        return (value > 0 ? "+" : "") + "\(count(value))円"
    }

    /// スマホの半分の幅に収まる金額。「2,841万円」「1.23億円」。
    static func yenShort(_ value: Int?, signed: Bool = false) -> String {
        guard let value else { return noValue }
        let sign = value < 0 ? "-" : signed && value > 0 ? "+" : ""
        let amount = abs(value)
        let man = Int((Double(amount) / 10_000).rounded())
        if man >= 10_000 { return sign + String(format: "%.2f億円", Double(man) / 10_000) }
        if amount >= 10_000 { return "\(sign)\(count(man))万円" }
        return "\(sign)\(count(amount))円"
    }

    private static func oneDecimal(_ bp: Int) -> String {
        (Double(bp) / 100).formatted(
            .number.locale(locale).precision(.fractionLength(1)).rounded(rule: .toNearestOrAwayFromZero)
        )
    }

    /// 1 万分の 1 の率を「28.5%」に。
    static func rate(_ bp: Int?) -> String {
        guard let bp else { return noValue }
        return oneDecimal(bp) + "%"
    }

    /// 率どうしの差。「+1.2pt」。丸めて 0 になれば符号を付けない。
    static func points(_ bp: Int?) -> String {
        guard let bp else { return noValue }
        let text = oneDecimal(abs(bp))
        let zero = text == oneDecimal(0)
        return (zero ? "" : bp > 0 ? "+" : "-") + text + "pt"
    }

    static func isNegative(_ value: Int?) -> Bool { (value ?? 0) < 0 }
    static func isOver(_ value: Int?) -> Bool { (value ?? 0) > 0 }
}

private typealias F = InsightFormat
typealias StoreRow = StoreDailyPl.Site

extension StoreDailyPl.Site {
    var salesBlock: StoreDailyPl.Sales { sales ?? .init() }
    var flBlock: StoreDailyPl.FL { fl ?? .init() }
    var profitBlock: StoreDailyPl.Profit { profit ?? .init() }
}

extension StoreDailyPl.FL {
    var laborLine: StoreDailyPl.Ratio { labor ?? .init() }
    var foodLine: StoreDailyPl.Ratio { food ?? .init() }
    var liquorLine: StoreDailyPl.Ratio { liquor ?? .init() }
    var totalLine: StoreDailyPl.Ratio { total ?? .init() }
}

extension StoreDailyPl {
    var totalSales: Sales { total?.sales ?? .init() }
    var totalFl: FL { total?.fl ?? .init() }
    var totalProfit: Profit { total?.profit ?? .init() }
}

enum StoreInsights {
    // MARK: - 共通

    static func ratioBp(_ part: Int, _ whole: Int) -> Int? {
        whole > 0 ? Int((Double(part) / Double(whole) * 10_000).rounded()) : nil
    }

    /// 計算できたお店が一部だけのとき、その数を伝える。
    static func coverage(_ report: StoreDailyPl, _ pick: (StoreRow) -> Int?) -> String? {
        let known = report.sites.filter { pick($0) != nil }.count
        if known == 0 { return "まだ計算できるお店がありません" }
        return known < report.sites.count ? "\(report.sites.count) 店のうち \(known) 店の数字" : nil
    }

    /// 数字はあるのに比べる相手が無いお店があるとき、比べた店数。すべて比べたら nil。
    static func partlyCompared(
        _ report: StoreDailyPl, shown: (StoreRow) -> Int?, target: (StoreRow) -> Int?
    ) -> Int? {
        let known = report.sites.filter { shown($0) != nil }
        let compared = known.filter { target($0) != nil }.count
        return compared > 0 && compared < known.count ? compared : nil
    }

    static func joinNotes(_ notes: [String?]) -> String? {
        let kept = notes.compactMap { $0 }.filter { !$0.isEmpty }
        return kept.isEmpty ? nil : kept.joined(separator: "・")
    }

    static func comparedNote(_ stores: Int?, _ what: String = "差は") -> String? {
        stores.map { "\(what) \($0) 店で比較" }
    }

    /// 予算と売上の両方があるお店だけで出した、累計売上の達成率。
    static func budgetRateBp(_ report: StoreDailyPl) -> Int? {
        var sales = 0
        var budget = 0
        for site in report.sites {
            guard let mtdBudget = site.salesBlock.mtdBudget, let mtdSales = site.salesBlock.mtdSales else { continue }
            sales += mtdSales
            budget += mtdBudget
        }
        return ratioBp(sales, budget)
    }

    static func weekAgoSales(_ weekAgo: StoreDailyPl?) -> (StoreRow) -> Int? {
        var before: [String: Int?] = [:]
        for site in weekAgo?.sites ?? [] { before[site.id] = site.salesBlock.daySales }
        return { site in before[site.id] ?? nil }
    }

    /// 前の週の同じ曜日との比。両方の日に売上があるお店だけで比べる。
    static func weekOverWeekBp(_ report: StoreDailyPl, _ weekAgo: StoreDailyPl?) -> Int? {
        let before = weekAgoSales(weekAgo)
        var now = 0
        var last = 0
        for site in report.sites {
            guard let day = site.salesBlock.daySales, let previous = before(site) else { continue }
            now += day
            last += previous
        }
        return ratioBp(now, last).map { $0 - 10_000 }
    }

    static func signedRate(_ bp: Int) -> String {
        let text = F.points(bp)
        return text.hasSuffix("pt") ? String(text.dropLast(2)) + "%" : text
    }

    /// 見ている日より前に、売上が未入力の営業日があるお店の数。月の累計が少なく出る。
    static func storesWithGaps(_ report: StoreDailyPl) -> Int {
        report.sites.filter { ($0.missingSalesDays ?? 0) > 0 }.count
    }

    /// 月の予算が無いお店があるとき、月末の見込みを予算と比べた店数。
    static func budgetedPace(_ report: StoreDailyPl) -> Int? {
        partlyCompared(report, shown: { $0.profitBlock.pace }, target: { $0.profitBlock.monthBudget })
    }

    // MARK: - 数字のカード

    static func costTile(_ report: StoreDailyPl, _ pick: (StoreDailyPl.FL) -> StoreDailyPl.Ratio) -> Tile {
        let line = pick(report.totalFl)
        return Tile(
            value: F.rate(line.actualBp),
            note: line.diffBp.map { "設定との差 \(F.points($0))" },
            bad: F.isOver(line.diffBp),
            // 率はすべてのお店、設定との差は設定のあるお店だけなので、別々に伝える。
            coverage: joinNotes([
                coverage(report) { pick($0.flBlock).actualBp },
                comparedNote(partlyCompared(
                    report, shown: { pick($0.flBlock).actualBp }, target: { pick($0.flBlock).diffBp }
                )),
            ])
        )
    }

    static func daySales(_ report: StoreDailyPl, weekAgo: StoreDailyPl?) -> Tile {
        let sales = report.totalSales
        let week = weekOverWeekBp(report, weekAgo)
        let missing = report.missingSalesSites?.count ?? 0
        let daySalesOf: (StoreRow) -> Int? = { $0.salesBlock.daySales }
        return Tile(
            value: F.yenShort(sales.daySales),
            note: sales.dayDiff.map { "予算との差 \(F.yenShort($0, signed: true))" },
            bad: F.isNegative(sales.dayDiff),
            coverage: joinNotes([
                comparedNote(partlyCompared(report, shown: daySalesOf, target: { $0.salesBlock.dayDiff })),
                week.map { "先週の同じ曜日より \(signedRate($0))" },
                comparedNote(partlyCompared(report, shown: daySalesOf, target: weekAgoSales(weekAgo)), "先週と"),
                missing > 0 ? "\(missing) 店が未入力" : nil,
            ])
        )
    }

    static func budgetRate(_ report: StoreDailyPl) -> Tile {
        let mtdDiff = report.totalSales.mtdDiff
        let gaps = storesWithGaps(report)
        return Tile(
            value: F.rate(budgetRateBp(report)),
            note: mtdDiff.map { "予算との差 \(F.yenShort($0, signed: true))" },
            bad: F.isNegative(mtdDiff),
            coverage: joinNotes([
                coverage(report) { $0.salesBlock.mtdDiff },
                gaps > 0 ? "\(gaps) 店で前の日の売上が未入力" : nil,
            ])
        )
    }

    static func pace(_ report: StoreDailyPl) -> Tile {
        let profit = report.totalProfit
        return Tile(
            value: F.yenShort(profit.pace),
            note: profit.budgetAchievementBp.map { "月の予算の \(F.rate($0))" },
            bad: (profit.budgetAchievementBp ?? 10_000) < 10_000,
            coverage: joinNotes([
                coverage(report) { $0.profitBlock.pace },
                comparedNote(budgetedPace(report), "予算と"),
            ])
        )
    }

    static func lastYear(_ report: StoreDailyPl) -> Tile {
        let sales = report.totalSales
        return Tile(
            value: F.rate(sales.lastYearRatioBp),
            note: sales.lastYearDiff.map { "前年との差 \(F.yenShort($0, signed: true))" },
            bad: F.isNegative(sales.lastYearDiff),
            coverage: coverage(report) { $0.salesBlock.lastYearDiff }
        )
    }

    static func storeProfit(_ report: StoreDailyPl) -> Tile {
        let profit = report.totalProfit
        let note: String? = if let achievement = profit.profitAchievementBp {
            "目標の \(F.rate(achievement))"
        } else if let rate = profit.profitRateBp {
            "利益率 \(F.rate(rate))"
        } else {
            nil
        }
        return Tile(
            value: F.yenShort(profit.profit),
            note: note,
            bad: F.isNegative(profit.profit) || (profit.profitAchievementBp ?? 10_000) < 10_000,
            coverage: joinNotes([
                coverage(report) { $0.profitBlock.profit },
                comparedNote(
                    partlyCompared(report, shown: { $0.profitBlock.profit }, target: { $0.profitBlock.profitTarget }),
                    "目標と"
                ),
            ])
        )
    }

    static func cashFlow(_ report: StoreDailyPl) -> Tile {
        Tile(
            value: F.yenShort(report.cashFlow),
            bad: F.isNegative(report.cashFlow),
            coverage: report.wholeCompany == true
                ? coverage(report) { $0.profitBlock.profit }
                : "会社全体を見るときに出ます"
        )
    }

    /// 日次PLから作る数字のカード。日次PLから作らないカードは nil。
    static func tile(_ id: ExecutiveCardID, report: StoreDailyPl, weekAgo: StoreDailyPl?) -> Tile? {
        switch id {
        case .daySales: daySales(report, weekAgo: weekAgo)
        case .budgetRate: budgetRate(report)
        case .pace: pace(report)
        case .lastYear: lastYear(report)
        case .laborRate: costTile(report) { $0.laborLine }
        case .foodRate: costTile(report) { $0.foodLine }
        case .liquorRate: costTile(report) { $0.liquorLine }
        case .flRate: costTile(report) { $0.totalLine }
        case .storeProfit: storeProfit(report)
        case .cashFlow: cashFlow(report)
        default: nil
        }
    }

    // MARK: - 日次速報から作るカード（客数・客単価）

    static func flashTile(_ id: ExecutiveCardID, _ response: DailyFlashResponse) -> Tile? {
        let total = response.rows.first { $0.kind == "total" }
        let int: (Double?) -> Int? = { $0.map { Int($0.rounded()) } }
        switch id {
        case .customers:
            return Tile(
                value: int(total?.mtdCustomerCount).map { "\(F.count($0))人" } ?? F.noValue,
                note: int(total?.dayCustomerCount).map { "この日 \(F.count($0))人" },
                coverage: guestCoverage(response.rows)
            )
        case .averageSpend:
            let yen = response.report?.currency == "JPY"
            return Tile(
                value: yen ? int(total?.mtdAverageSpend).map { "\(F.count($0))円" } ?? F.noValue : F.noValue,
                note: yen ? int(total?.dayAverageSpend).map { "この日 \(F.count($0))円" } : nil,
                coverage: guestCoverage(response.rows)
            )
        default:
            return nil
        }
    }

    static func guestCoverage(_ rows: [DailyFlashResponse.Row]) -> String? {
        let sites = rows.filter { $0.kind == "site" }
        let known = sites.filter { $0.mtdCustomerCount != nil }.count
        if known == 0 { return "客数がまだ入っていません" }
        if known < sites.count { return "\(sites.count) 店のうち \(known) 店の数字" }
        return sites.contains { ($0.mtdCustomerCountDays ?? 0) < ($0.adoptedDays ?? 0) } ? "客数の無い日があります" : nil
    }

    // MARK: - 今日の結論

    struct Headline: Sendable, Equatable {
        var verdict: String
        var bad: Bool
        var lines: [String]
    }

    private static func monthOf(_ report: StoreDailyPl) -> String {
        let month = Int(report.businessDate.dropFirst(5).prefix(2)) ?? 0
        return "\(month)月"
    }

    private static func onStores(_ stores: Int?) -> String {
        stores.map { "（\($0) 店で比較）" } ?? ""
    }

    private static func unsigned(_ points: String) -> String {
        points.replacingOccurrences(of: "+", with: "")
    }

    /// 会社の今の様子を、ふだんの言葉で数行にする。
    static func headline(_ report: StoreDailyPl) -> Headline {
        let sales = report.totalSales
        let fl = report.totalFl.totalLine
        let profit = report.totalProfit
        guard let mtdSales = sales.mtdSales else {
            return Headline(
                verdict: "\(monthOf(report))の売上はまだ入っていません",
                bad: false,
                lines: ["お店の売上を入れると、ここに結論が出ます。"]
            )
        }
        var lines: [String] = []
        let total = "\(monthOf(report))の累計は \(F.yenShort(mtdSales))"
        let budgeted = report.sites.filter { $0.salesBlock.mtdDiff != nil }
        if let diff = sales.mtdDiff {
            lines.append(
                diff == 0
                    ? "\(total)で、予算とちょうど同じです。"
                    : "\(total)。予算より \(F.yenShort(abs(diff))) \(diff > 0 ? "多い" : "少ない")です（達成率 \(F.rate(budgetRateBp(report)))）。"
            )
            if budgeted.count < report.sites.count {
                lines.append("予算と比べたのは、\(report.sites.count) 店のうち \(budgeted.count) 店です。")
            }
        } else {
            lines.append("予算を入れると、予算と比べた結論が出ます。")
        }
        if let pace = profit.pace, let achievement = profit.budgetAchievementBp {
            lines.append(
                "このペースなら月末は \(F.yenShort(pace))、月の予算の \(F.rate(achievement))\(onStores(budgetedPace(report))) です。"
            )
        }
        if let ratio = sales.lastYearRatioBp {
            let compared = partlyCompared(report, shown: { $0.salesBlock.mtdSales }, target: { $0.salesBlock.lastYearMtd })
            lines.append("前年の同じ時期の \(F.rate(ratio))\(onStores(compared)) です。")
        }
        if let actual = fl.actualBp, let diff = fl.diffBp {
            lines.append(
                diff == 0
                    ? "FL比率は \(F.rate(actual)) で、設定どおりです。"
                    : "FL比率は \(F.rate(actual)) で、設定より \(unsigned(F.points(abs(diff)))) \(diff > 0 ? "高い" : "低い")です。"
            )
            let known = report.sites.filter { $0.flBlock.totalLine.diffBp != nil }.count
            if known < report.sites.count {
                lines.append("FL比率を設定と比べたのは、\(report.sites.count) 店のうち \(known) 店です。")
            }
        }
        let missing = report.missingSalesSites?.count ?? 0
        if missing > 0 { lines.append("\(missing) 店の売上がまだ入っていないので、数字は途中です。") }
        let gaps = storesWithGaps(report)
        if gaps > 0 {
            lines.append("\(gaps) 店は、前の日までに売上が入っていない日があるので、累計は実際より少なく出ています。")
        }
        let verdict: String = switch sales.mtdDiff {
        case nil: total
        case let diff? where diff < 0: "売上は予算を下回っています"
        case 0?: "売上は予算どおりです"
        default: "売上は予算を上回っています"
        }
        return Headline(verdict: verdict, bad: F.isNegative(sales.mtdDiff), lines: lines)
    }

    // MARK: - 気をつけるお店

    struct StoreAlert: Sendable, Equatable {
        var site: StoreRow
        var reasons: [String]
    }

    /// 気をつけるお店。しきい値は、会社が入れた予算と FL の設定をそのまま使う。
    /// 理由の多い順、同じ数なら予算に足りない金額の大きい順。
    static func alerts(_ report: StoreDailyPl) -> [StoreAlert] {
        let found = report.sites.map { site -> StoreAlert in
            var reasons: [String] = []
            let sales = site.salesBlock
            if let diff = sales.mtdDiff, diff < 0 {
                reasons.append(
                    "予算より \(F.yenShort(-diff)) 少ない（達成率 \(F.rate(ratioBp(sales.mtdSales ?? 0, sales.mtdBudget ?? 0)))）"
                )
            }
            if let over = site.flBlock.totalLine.diffBp, over > 0 {
                reasons.append("FL比率が設定より \(unsigned(F.points(over))) 高い")
            }
            if let profit = site.profitBlock.profit, profit < 0 {
                reasons.append("このペースだと \(F.yenShort(-profit)) の赤字の見込み")
            }
            if site.openDay == true && sales.daySales == nil { reasons.append("この日の売上が未入力") }
            if let days = site.missingSalesDays, days > 0 { reasons.append("前の日までの売上が \(days) 日分未入力") }
            return StoreAlert(site: site, reasons: reasons)
        }
        return found.enumerated()
            .filter { !$0.element.reasons.isEmpty }
            .sorted { a, b in
                let (x, y) = (a.element, b.element)
                if x.reasons.count != y.reasons.count { return x.reasons.count > y.reasons.count }
                let (dx, dy) = (x.site.salesBlock.mtdDiff ?? 0, y.site.salesBlock.mtdDiff ?? 0)
                if dx != dy { return dx < dy }
                return a.offset < b.offset
            }
            .map(\.element)
    }

    /// 予算も FL の設定も無ければ、「問題なし」とは言えない。
    static func canJudgeStores(_ report: StoreDailyPl) -> Bool {
        report.sites.contains { $0.salesBlock.mtdDiff != nil || $0.flBlock.totalLine.diffBp != nil }
    }

    /// 予算との差・FL比率・利益のどれかが分からず、気をつけるお店かを確かめきれないお店の数。
    static func partlyJudgedStores(_ report: StoreDailyPl) -> Int {
        report.sites.filter {
            $0.salesBlock.mtdDiff == nil || $0.flBlock.totalLine.diffBp == nil || $0.profitBlock.profit == nil
        }.count
    }
}

/// お店のランキングの並べ方。Web 版の RANKINGS と同じ 5 つ。
enum StoreRanking: String, CaseIterable, Identifiable, Sendable {
    case sales, diff, lastYear, fl, profit

    var id: String { rawValue }

    var label: String {
        switch self {
        case .sales: "売上の多い順"
        case .diff: "予算差の悪い順"
        case .lastYear: "前年比の低い順"
        case .fl: "FL比率の高い順"
        case .profit: "利益の少ない順"
        }
    }

    /// 小さいほど上。値がないお店は最後。
    private func order(_ row: StoreRow) -> Int? {
        switch self {
        case .diff: row.salesBlock.mtdDiff
        case .fl: row.flBlock.totalLine.actualBp.map { -$0 }
        case .lastYear: row.salesBlock.lastYearRatioBp
        case .profit: row.profitBlock.profit
        case .sales: row.salesBlock.mtdSales.map { -$0 }
        }
    }

    func value(_ row: StoreRow) -> String {
        switch self {
        case .sales: F.yen(row.salesBlock.mtdSales)
        case .diff: F.signedYen(row.salesBlock.mtdDiff)
        case .lastYear: F.rate(row.salesBlock.lastYearRatioBp)
        case .fl: F.rate(row.flBlock.totalLine.actualBp)
        case .profit: F.yen(row.profitBlock.profit)
        }
    }

    func note(_ row: StoreRow) -> String {
        switch self {
        case .sales: "予算との差 \(F.signedYen(row.salesBlock.mtdDiff))"
        case .diff: "累計売上 \(F.yen(row.salesBlock.mtdSales))"
        case .lastYear: "前年との差 \(F.signedYen(row.salesBlock.lastYearDiff))"
        case .fl: "設定との差 \(F.points(row.flBlock.totalLine.diffBp))"
        case .profit: "利益率 \(F.rate(row.profitBlock.profitRateBp))"
        }
    }

    func bad(_ row: StoreRow) -> Bool {
        switch self {
        case .sales, .diff: F.isNegative(row.salesBlock.mtdDiff)
        case .lastYear: F.isNegative(row.salesBlock.lastYearDiff)
        case .fl: F.isOver(row.flBlock.totalLine.diffBp)
        case .profit: F.isNegative(row.profitBlock.profit)
        }
    }

    func sorted(_ rows: [StoreRow]) -> [StoreRow] {
        rows.enumerated()
            .sorted { a, b in
                let x = order(a.element) ?? .max
                let y = order(b.element) ?? .max
                return x != y ? x < y : a.offset < b.offset
            }
            .map(\.element)
    }
}
