import Foundation

/// 数字の見せ方。Web 版の formatMetric / formatJpy と同じ出し方にする。
enum Formatters {
    /// 「￥1,234,567」。Web 版（ブラウザの ja-JP）と同じ全角の円記号にそろえる。
    static func jpy(_ value: Double) -> String {
        value.formatted(
            .currency(code: "JPY")
                .locale(Locale(identifier: "ja_JP"))
                .precision(.fractionLength(0))
        )
        .replacingOccurrences(of: "\u{00A5}", with: "\u{FFE5}")
    }

    static func metric(_ metric: Metric, currency: Bool, unit: String?) -> String {
        guard let value = metric.value else { return "—" }
        if currency { return jpy(value) }
        let number = value.formatted(.number.locale(Locale(identifier: "ja_JP")).precision(.fractionLength(0...2)))
        return number + (unit.map { " \($0)" } ?? "") + (metric.atLeast ? " 以上" : "")
    }

    static func percent(_ value: Double) -> String {
        String(format: "%.1f%%", value)
    }

    /// 「09:05 時点」
    static func readAt(_ date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d 時点", parts.hour ?? 0, parts.minute ?? 0)
    }
}
