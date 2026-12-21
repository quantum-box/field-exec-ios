import Foundation
import Observation

/// 店舗別の日次PL（`GET …/reports/store-daily-pl`、JSON）。Excel の「PL表」と同じ 3 つのまとまり
/// （売上管理・FL 管理・前年比と利益）を、店ごとと会社の合計で持つ。
/// 数字はどれも、まだ入っていなければ nil。率は 1 万分の 1（2691 は 26.91%）。
struct StoreDailyPl: Decodable, Equatable, Sendable {
    struct Sales: Decodable, Equatable, Sendable {
        var dayBudget: Int?
        var daySales: Int?
        var dayDiff: Int?
        var mtdBudget: Int?
        var mtdSales: Int?
        var mtdDiff: Int?
        var pace: Int?
        var lastYearMtd: Int?
        var lastYearDiff: Int?
        var lastYearRatioBp: Int?
    }

    struct Ratio: Decodable, Equatable, Sendable {
        var targetBp: Int?
        var actualBp: Int?
        var diffBp: Int?
        var cost: Int?
    }

    struct FL: Decodable, Equatable, Sendable {
        var labor: Ratio?
        var food: Ratio?
        var liquor: Ratio?
        var total: Ratio?
    }

    struct Profit: Decodable, Equatable, Sendable {
        var monthBudget: Int?
        var pace: Int?
        var budgetAchievementBp: Int?
        var profitTarget: Int?
        var profit: Int?
        var profitAchievementBp: Int?
        var profitRateBp: Int?
        var lastYearMonth: Int?
        var lastYearMonthDiff: Int?
    }

    struct Site: Decodable, Equatable, Sendable, Identifiable {
        var siteId: String?
        var siteCode: String?
        var siteName: String
        var sales: Sales?
        var fl: FL?
        var profit: Profit?
        var missingSalesDays: Int?
        /// この日が営業日か。
        var openDay: Bool?
        var notes: [String]?
        var sources: [String: String]?

        var id: String { siteId ?? siteName }
    }

    struct Total: Decodable, Equatable, Sendable {
        var sales: Sales?
        var fl: FL?
        var profit: Profit?
    }

    /// 月初から表の日までの、1 日ごとの会社全体の売上と予算。
    struct Day: Decodable, Equatable, Sendable {
        var date: String
        var sales: Int?
        var budget: Int?
        /// 営業日なのに、この日の売上が入っていない店の数。
        var missingSites: Int?
        /// この日の予算が入っていない店の数。古い API は返さない。
        var missingBudgetSites: Int?
    }

    struct CompanyLine: Decodable, Equatable, Sendable {
        var label: String
        var amount: Int?
    }

    var average: FL?
    var lines: [CompanyLine]?
    var title: String
    var businessDate: String
    var sites: [Site]
    var total: Total?
    var notes: [String]?
    /// この日の売上が入っていない店の名前。
    var missingSalesSites: [String]?
    var daily: [Day]?
    /// 売上利益に、借入・リースなど会社全体の行を足した金額。
    var cashFlow: Int?
    /// すべてのお店を見ているか。
    var wholeCompany: Bool?
}

/// 表のまとまり。Excel の PL 表の 3 つのブロック。
enum PlBlock: String, CaseIterable, Identifiable, Sendable {
    case sales
    case fl
    case profit

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sales: "売上"
        case .fl: "FL"
        case .profit: "利益"
        }
    }

    var heading: String {
        switch self {
        case .sales: "売上管理"
        case .fl: "FL 管理（売上に対する費用の割合）"
        case .profit: "前年比・利益"
        }
    }
}

/// 表の 1 行に並べる数字。名前と、見せる文字。
struct PlFigure: Equatable, Sendable, Identifiable {
    enum Tone: Sendable { case plain, good, bad }

    let label: String
    let value: String
    var tone: Tone = .plain
    /// 大きく出す数字（行の先頭）。
    var lead = false

    var id: String { label }
}

/// 数字の見せ方。入っていない数字は「未入力」。
enum PlFormat {
    static let missing = "未入力"

    static func yen(_ value: Int?) -> String {
        value.map { Formatters.jpy(Double($0)) } ?? missing
    }

    /// 差。プラスに「+」を付ける。
    static func signedYen(_ value: Int?) -> String {
        guard let value else { return missing }
        return (value > 0 ? "+" : "") + Formatters.jpy(Double(value))
    }

    /// 1 万分の 1 の率を「26.9%」に。
    static func percent(_ bp: Int?) -> String {
        bp.map { Formatters.percent(Double($0) / 100) } ?? missing
    }

    /// 率の差を「+0.4pt」に。
    static func points(_ bp: Int?) -> String {
        guard let bp else { return missing }
        return (bp > 0 ? "+" : "") + String(format: "%.1fpt", Double(bp) / 100)
    }

    static func tone(_ value: Int?, higherIsBetter: Bool) -> PlFigure.Tone {
        guard let value, value != 0 else { return .plain }
        return (value > 0) == higherIsBetter ? .good : .bad
    }

    /// まとまりごとに、その行に並べる数字。
    static func figures(_ block: PlBlock, sales: StoreDailyPl.Sales?, fl: StoreDailyPl.FL?, profit: StoreDailyPl.Profit?) -> [PlFigure] {
        switch block {
        case .sales:
            let s = sales ?? .init()
            return [
                PlFigure(label: "当日売上", value: yen(s.daySales), lead: true),
                PlFigure(label: "当日予算", value: yen(s.dayBudget)),
                PlFigure(label: "当日差", value: signedYen(s.dayDiff), tone: tone(s.dayDiff, higherIsBetter: true)),
                PlFigure(label: "月累計", value: yen(s.mtdSales)),
                PlFigure(label: "累計予算", value: yen(s.mtdBudget)),
                PlFigure(label: "累計差", value: signedYen(s.mtdDiff), tone: tone(s.mtdDiff, higherIsBetter: true)),
                PlFigure(label: "着地見込み", value: yen(s.pace)),
                PlFigure(label: "前年比", value: percent(s.lastYearRatioBp)),
            ]
        case .fl:
            let f = fl ?? .init()
            func ratio(_ name: String, _ r: StoreDailyPl.Ratio?, lead: Bool = false) -> [PlFigure] {
                [
                    PlFigure(label: name, value: percent(r?.actualBp), lead: lead),
                    PlFigure(label: "\(name)の目標", value: percent(r?.targetBp)),
                    PlFigure(label: "\(name)の差", value: points(r?.diffBp), tone: tone(r?.diffBp, higherIsBetter: false)),
                ]
            }
            return ratio("FL 計", f.total, lead: true) + ratio("人件費", f.labor) + ratio("食材", f.food)
                + (f.liquor?.actualBp == nil && f.liquor?.targetBp == nil ? [] : ratio("酒", f.liquor))
        case .profit:
            let p = profit ?? .init()
            return [
                PlFigure(label: "利益", value: yen(p.profit), lead: true),
                PlFigure(label: "利益率", value: percent(p.profitRateBp)),
                PlFigure(label: "利益目標", value: yen(p.profitTarget)),
                PlFigure(label: "利益の達成率", value: percent(p.profitAchievementBp)),
                PlFigure(label: "月の予算", value: yen(p.monthBudget)),
                PlFigure(label: "予算の達成見込み", value: percent(p.budgetAchievementBp)),
                PlFigure(label: "前年の月の売上", value: yen(p.lastYearMonth)),
                PlFigure(label: "前年との差", value: signedYen(p.lastYearMonthDiff), tone: tone(p.lastYearMonthDiff, higherIsBetter: true)),
            ]
        }
    }
}

/// 1 日分の店舗別の日次PLを、スマホで見る表のために読む。
@MainActor
@Observable
final class StoreDailyPlModel {
    enum Load: Equatable {
        case loading
        case problem(ReportProblem)
        case ready(StoreDailyPl)
    }

    private(set) var load: Load = .loading
    var block: PlBlock = .sales
    private let client: FeatureClient
    let ymd: String

    init(client: FeatureClient, ymd: String) {
        self.client = client
        self.ymd = ymd
    }

    func refresh() async {
        do {
            let report = try await client.get(StoreDailyPl.self, ReportsModel.path, [("businessDate", ymd)])
            load = report.sites.isEmpty ? .problem(.noStores) : .ready(report)
        } catch FieldAPIError.unauthorized {
            client.onSessionExpired()
        } catch {
            let problem = ReportProblem(error)
            if case .ready = load, problem == .failed { return }
            load = .problem(problem)
        }
    }
}
