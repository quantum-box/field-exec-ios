import Foundation

/// 業務の日付と時刻。端末の地域にかかわらず日本時間で読み書きする。
enum FieldDay {
    static let timeZone = TimeZone(identifier: "Asia/Tokyo")!

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = Locale(identifier: "ja_JP")
        return calendar
    }

    /// 「2026-03-15」
    static func ymd(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func date(ymd: String) -> Date? {
        let parts = ymd.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func adding(days: Int, to date: Date) -> Date {
        calendar.date(byAdding: .day, value: days, to: date) ?? date
    }

    /// 「3月15日(日)」
    static func label(_ date: Date) -> String {
        let parts = calendar.dateComponents([.month, .day, .weekday], from: date)
        let weekday = ["日", "月", "火", "水", "木", "金", "土"][(parts.weekday ?? 1) - 1]
        return "\(parts.month ?? 0)月\(parts.day ?? 0)日(\(weekday))"
    }

    /// 「09:05」
    static func time(_ date: Date) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// API の時刻（ISO 8601）を「09:05」にする。読めなければ「--:--」。
    static func time(iso: String) -> String {
        ISODate.parse(iso).map(time) ?? "--:--"
    }
}
