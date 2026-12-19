import SwiftUI

/// 気をつけるお店・ランキングで最初に出す店の数。残りは「ほか n 店も見る」で開く。
let insightRowLimit = 5

/// 1 つの数字と、比べた結果の一言。悪いほうは赤くする。
struct TileBody: View {
    let tile: Tile

    var body: some View {
        Text(tile.value)
            .font(.system(size: 32, weight: .bold, design: .rounded))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.5)
        if let note = tile.note {
            Text(note)
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(tile.bad ? .red : .secondary)
        }
        if let coverage = tile.coverage {
            Text(coverage)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

/// 日次PLそのものを描くカード。
struct StoreReportBody: View {
    let kind: ExecutiveCardKind
    let report: StoreDailyPl

    var body: some View {
        switch kind {
        case .headline: HeadlineBody(report: report)
        case .alerts: AlertsBody(report: report)
        case .ranking: RankingBody(report: report)
        case .trend: TrendBody(report: report)
        default: EmptyView()
        }
    }
}

private struct HeadlineBody: View {
    let report: StoreDailyPl

    var body: some View {
        let headline = StoreInsights.headline(report)
        VStack(alignment: .leading, spacing: 6) {
            Text(headline.verdict)
                .font(.title3.weight(.bold))
                .foregroundStyle(headline.bad ? .red : .primary)
            ForEach(headline.lines, id: \.self) { line in
                Text(line)
                    .font(.subheadline)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 4)
        .accessibilityElement(children: .combine)
    }
}

private struct AlertsBody: View {
    let report: StoreDailyPl
    @State private var showAll = false

    var body: some View {
        let alerts = StoreInsights.alerts(report)
        let partly = StoreInsights.partlyJudgedStores(report)
        let unknown = partly > 0
            ? "\(partly) 店は、予算・FL比率・利益のどれかがまだ分からず、すべては確かめられていません。"
            : ""
        if alerts.isEmpty {
            Quiet(
                !StoreInsights.canJudgeStores(report)
                    ? "予算と FL の設定を入れると、気をつけるお店が出ます。"
                    : unknown.isEmpty
                        ? "予算・FL比率・利益とも、気をつけるお店はありません。"
                        : "今わかる数字では、気をつけるお店はありません。\(unknown)"
            )
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(alerts.count) 店 / \(report.sites.count) 店")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.red)
                if !unknown.isEmpty {
                    Text(unknown).font(.caption).foregroundStyle(.secondary)
                }
                let shown = showAll ? alerts : Array(alerts.prefix(insightRowLimit))
                ForEach(shown, id: \.site.id) { alert in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(alert.site.siteName)
                            .font(.subheadline.weight(.medium))
                        ForEach(alert.reasons, id: \.self) { reason in
                            Text(reason)
                                .font(.footnote)
                                .monospacedDigit()
                                .foregroundStyle(.red)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                MoreButton(rest: alerts.count - shown.count, showAll: $showAll)
            }
            .padding(.top, 6)
        }
    }
}

private struct RankingBody: View {
    let report: StoreDailyPl
    @State private var order: StoreRanking = .sales
    @State private var showAll = false

    var body: some View {
        let sorted = order.sorted(report.sites)
        let shown = showAll ? sorted : Array(sorted.prefix(insightRowLimit))
        VStack(alignment: .leading, spacing: 10) {
            Picker("並べ方", selection: $order) {
                ForEach(StoreRanking.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .padding(.leading, -12)
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, row in
                let value = order.value(row)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(value == InsightFormat.noValue ? "" : "\(index + 1)")
                        .font(.footnote.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 20, alignment: .trailing)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(row.siteName)
                                .font(.subheadline)
                                .lineLimit(1)
                            Spacer(minLength: 12)
                            Text(value)
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                        }
                        Text(order.note(row))
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(order.bad(row) ? .red : .secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            MoreButton(rest: sorted.count - shown.count, showAll: $showAll)
        }
        .padding(.top, 2)
    }
}

/// 「ほか n 店も見る」。押すとすべてのお店を出し、もう一度押すと戻す。
private struct MoreButton: View {
    let rest: Int
    @Binding var showAll: Bool

    var body: some View {
        if showAll {
            Button("少なく見る") { showAll = false }
                .font(.footnote)
        } else if rest > 0 {
            Button("ほか \(rest) 店も見る") { showAll = true }
                .font(.footnote)
        }
    }
}

/// 月初からの日ごとの売上。棒が売上、横の線がその日の予算。棒を押すと、その日の数字が上に出る。
private struct TrendBody: View {
    let report: StoreDailyPl
    @State private var picked: String?

    var body: some View {
        let days = report.daily ?? []
        if !days.contains(where: { $0.sales != nil }) {
            Quiet("日ごとの売上を入れると、グラフが出ます。")
        } else {
            let lastWithSales = days.lastIndex { $0.sales != nil } ?? 0
            let selected = days.firstIndex { $0.date == picked } ?? lastWithSales
            let day = days[selected]
            let top = max(days.map { max($0.sales ?? 0, $0.budget ?? 0) }.max() ?? 0, 1)
            // 売上か予算の無いお店があると、合計どうしの差は実際より大きく出るので出さない。
            let comparable = (day.missingSites ?? 0) == 0 && day.missingBudgetSites == 0
            let diff: Int? = comparable ? day.sales.flatMap { sales in day.budget.map { sales - $0 } } : nil
            let partial = days.contains { $0.sales != nil && ($0.missingSites ?? 0) > 0 }
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(day.sales == nil ? "未入力" : InsightFormat.yen(day.sales))
                        .font(.system(size: 26, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    dayLine(day, diff: diff)
                        .font(.caption)
                        .monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(Array(days.enumerated()), id: \.element.date) { index, item in
                        Bar(item: item, top: top, selected: index == selected)
                            .onTapGesture { picked = item.date }
                            .accessibilityElement()
                            .accessibilityLabel(
                                "\(TrendBody.dayOf(item.date)) 売上 \(InsightFormat.yen(item.sales)) 予算 \(InsightFormat.yen(item.budget))"
                            )
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { picked = item.date }
                    }
                }
                .frame(height: 120)
                HStack {
                    Text(TrendBody.dayOf(days[0].date))
                    Spacer()
                    Text("一番上 \(InsightFormat.yenShort(top))")
                    Spacer()
                    Text(TrendBody.dayOf(days[days.count - 1].date))
                }
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                Text("棒は売上、横の線は予算です。" + (partial ? "うすい棒は、売上が未入力のお店がある日です。" : ""))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 4)
        }
    }

    private func dayLine(_ day: StoreDailyPl.Day, diff: Int?) -> Text {
        var text = Text(TrendBody.label(day.date)).foregroundStyle(.secondary)
        if let diff {
            text = text + Text("・").foregroundStyle(.secondary)
                + Text("予算との差 \(InsightFormat.signedYen(diff))").foregroundStyle(diff < 0 ? .red : .secondary)
        }
        if let missing = day.missingSites, missing > 0 {
            text = text + Text("・\(missing) 店が未入力").foregroundStyle(.secondary)
        }
        if day.budget != nil, let noBudget = day.missingBudgetSites, noBudget > 0 {
            text = text + Text("・\(noBudget) 店はこの日の予算なし").foregroundStyle(.secondary)
        }
        return text
    }

    static func dayOf(_ ymd: String) -> String {
        let parts = ymd.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return ymd }
        return "\(parts[1])/\(parts[2])"
    }

    /// 「3月15日(日)」。
    static func label(_ ymd: String) -> String {
        FieldDay.date(ymd: ymd).map(FieldDay.label) ?? ymd
    }

    private struct Bar: View {
        let item: StoreDailyPl.Day
        let top: Int
        let selected: Bool

        var body: some View {
            GeometryReader { proxy in
                let height = proxy.size.height
                let ratio = { (value: Int?) in CGFloat(max(0, value ?? 0)) / CGFloat(top) }
                ZStack(alignment: .bottom) {
                    Rectangle().fill(Color.clear)
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.accentColor.opacity(selected ? 1 : (item.missingSites ?? 0) > 0 ? 0.3 : 0.6))
                        .frame(height: height * ratio(item.sales))
                    if item.budget != nil {
                        Rectangle()
                            .fill(Color.primary.opacity(0.7))
                            .frame(height: 1.5)
                            .offset(y: -height * ratio(item.budget))
                    }
                }
                .contentShape(Rectangle())
            }
        }
    }
}
