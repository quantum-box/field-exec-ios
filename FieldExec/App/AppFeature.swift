import Foundation

/// アプリに出せる画面。どれを出すかは、管理者が Field の「スマホアプリ」の設定で人ごとに決める。
/// rawValue は API との取り決め。アプリが知らない id は無視する。
enum AppFeature: String, CaseIterable, Sendable, Identifiable {
    case executiveDashboard = "executive-dashboard"
    case timecard
    case myShifts = "my-shifts"
    case workReports = "work-reports"
    case reservations

    var id: String { rawValue }

    var title: String {
        switch self {
        case .executiveDashboard: "ダッシュボード"
        case .timecard: "打刻"
        case .myShifts: "シフト"
        case .workReports: "日報"
        case .reservations: "予約"
        }
    }

    var systemImage: String {
        switch self {
        case .executiveDashboard: "chart.bar.fill"
        case .timecard: "clock.fill"
        case .myShifts: "calendar"
        case .workReports: "square.and.pencil"
        case .reservations: "person.2.fill"
        }
    }

    /// API の id を、知っているものだけ・重なりなしで、届いた順に読む。
    static func known(_ ids: [String]) -> [AppFeature] {
        var seen = Set<AppFeature>()
        return ids.compactMap(AppFeature.init(rawValue:)).filter { seen.insert($0).inserted }
    }
}
