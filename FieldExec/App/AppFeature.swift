import Foundation

/// アプリに出せる画面。どれを出すかは、管理者が Field の「スマホアプリ」の設定で人ごとに決める。
/// rawValue は API との取り決め。アプリが知らない id は無視する。
enum AppFeature: String, CaseIterable, Sendable, Identifiable {
    case executiveDashboard = "executive-dashboard"
    case reports
    case timecard
    case myShifts = "my-shifts"
    case workReports = "work-reports"
    case reservations

    var id: String { rawValue }

    var title: String {
        switch self {
        case .executiveDashboard: "ダッシュボード"
        case .reports: "レポート"
        case .timecard: "打刻"
        case .myShifts: "シフト"
        case .workReports: "日報"
        case .reservations: "予約"
        }
    }

    var systemImage: String {
        switch self {
        case .executiveDashboard: "chart.bar.fill"
        case .reports: "doc.text.fill"
        case .timecard: "clock.fill"
        case .myShifts: "calendar"
        case .workReports: "square.and.pencil"
        case .reservations: "person.2.fill"
        }
    }

    /// iPhone のタブは 5 つまで。入り切らない画面は「その他」の一覧に回す。
    static func tabs(_ features: [AppFeature]) -> (shown: [AppFeature], more: [AppFeature]) {
        guard features.count > 5 else { return (features, []) }
        return (Array(features.prefix(4)), Array(features.dropFirst(4)))
    }

    /// API の id を、知っているものだけ・重なりなしで、届いた順に読む。
    static func known(_ ids: [String]) -> [AppFeature] {
        var seen = Set<AppFeature>()
        return ids.compactMap(AppFeature.init(rawValue:)).filter { seen.insert($0).inserted }
    }
}
