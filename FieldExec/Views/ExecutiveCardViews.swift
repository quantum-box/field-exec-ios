import SwiftUI

/// 店舗別のカードに並べる店の数。残りは「ほか n 店」とまとめる。
let storeRowLimit = 8

/// 社長のスマホに出す数字のカード。縦 1 列で、結論の数字だけを大きく出す。
struct ExecutiveCardList: View {
    let cards: [DashboardCard]
    let values: ExecutiveCardValues?
    var snapshot: DashboardSnapshot?
    var onReport: ((WorkReportTarget) -> Void)?

    var body: some View {
        VStack(spacing: 12) {
            ForEach(cards, id: \.self) { card in
                switch card {
                case let .webOnly(_, title):
                    CardShell(title: title, when: "") {
                        Quiet("このカードは Web 版で見てください。")
                    }
                case let .card(id):
                    ExecutiveCardView(id: id, value: values?[id])
                        .environment(\.cardPeriod, snapshot.map {
                            id.periodLabel(day: $0.businessDate, scoped: !$0.dashboard.siteIds.isEmpty)
                        })
                case .workReport, .table, .report:
                    if let section = snapshot?.tables[card.key] {
                        DashboardTableCard(section: section, onReport: onReport)
                    } else {
                        CardShell(title: card.title, when: "") { Quiet("読み込み中…") }
                    }
                }
            }
        }
    }
}

private struct ExecutiveCardView: View {
    let id: ExecutiveCardID
    let value: ExecutiveCardValue?

    var body: some View {
        switch value {
        case .none:
            CardShell(id: id) { Quiet("読み込み中…") }
        case let .number(metric, note):
            NumberCard(id: id, metric: metric, note: note)
        case let .stores(rows, error, forbidden):
            StoreCard(id: id, rows: rows, error: error, forbidden: forbidden)
        case let .tile(tile, problem):
            CardShell(id: id) {
                if let problem {
                    ProblemText(problem: problem)
                } else if let tile {
                    TileBody(tile: tile)
                }
            }
        case let .report(report, problem):
            CardShell(id: id, combine: false) {
                if let problem {
                    ProblemText(problem: problem)
                } else if let report {
                    StoreReportBody(kind: id.definition.kind, report: report)
                }
            }
        }
    }
}

private struct ProblemText: View {
    let problem: CardProblem

    var body: some View {
        switch problem {
        case .forbidden:
            Quiet("この数字を見る権限がありません。")
        case let .failed(message):
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.red)
                .padding(.top, 4)
        }
    }
}

private extension EnvironmentValues {
    @Entry var cardPeriod: String?
}

struct CardShell<Content: View>: View {
    @Environment(\.cardPeriod) private var cardPeriod
    let title: String
    let when: String
    /// 読み上げで 1 つにまとめるか。押せる所のあるカードはまとめない。
    var combine = true
    @ViewBuilder let content: Content

    init(title: String, when: String, combine: Bool = true, @ViewBuilder content: () -> Content) {
        self.title = title
        self.when = when
        self.combine = combine
        self.content = content()
    }

    init(id: ExecutiveCardID, combine: Bool = true, @ViewBuilder content: () -> Content) {
        self.init(title: id.definition.title, when: id.definition.when, combine: combine, content: content)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(cardPeriod ?? when)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            content
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 12))
        .accessibilityElement(children: combine ? .combine : .contain)
    }
}

struct Quiet: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .padding(.top, 4)
    }
}

private struct NumberCard: View {
    let id: ExecutiveCardID
    let metric: Metric
    let note: String?

    var body: some View {
        let card = id.definition
        CardShell(id: id) {
            if metric.forbidden {
                Quiet("この数字を見る権限がありません。")
            } else {
                Text(Formatters.metric(metric, currency: card.currency, unit: card.unit))
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                if let note {
                    Text(note)
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                if let error = metric.error {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
        }
    }
}

private struct StoreCard: View {
    let id: ExecutiveCardID
    let rows: [StoreSalesRow]
    let error: String?
    let forbidden: Bool

    var body: some View {
        CardShell(id: id) {
            if forbidden {
                Quiet("店舗別の売上を見る権限がありません。")
            } else if let error {
                Text(error)
                    .font(.subheadline)
                    .foregroundStyle(.red)
                    .padding(.top, 4)
            } else if rows.isEmpty {
                Quiet("お店がまだ登録されていません。")
            } else {
                let shown = Array(rows.prefix(storeRowLimit))
                let top = max(shown.map { $0.netSales ?? 0 }.max() ?? 0, 1)
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { _, row in
                        StoreRowView(row: row, ratio: max(0, (row.netSales ?? 0) / top))
                    }
                    if rows.count > shown.count {
                        Text("ほか \(rows.count - shown.count) 店")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 6)
            }
        }
    }
}

private struct StoreRowView: View {
    let row: StoreSalesRow
    let ratio: Double

    var body: some View {
        VStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(row.name)
                    .font(.subheadline)
                    .lineLimit(1)
                Spacer(minLength: 12)
                Text(row.netSales.map(Formatters.jpy) ?? "未入力")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(row.netSales == nil ? .secondary : .primary)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(.tertiarySystemFill))
                    Capsule().fill(.tint).frame(width: proxy.size.width * ratio)
                }
            }
            .frame(height: 5)
            .accessibilityHidden(true)
        }
    }
}

#Preview("見本") {
    ScrollView {
        ExecutiveCardList(
            cards: [.card(.sales), .card(.grossProfit), .card(.storeSales), .card(.receivables), .table(.overview)],
            values: [
                .sales: .number(.ok(12_840_000)),
                .grossProfit: .number(.ok(4_620_000), note: "粗利率 36.0%"),
                .storeSales: .stores(rows: [
                    StoreSalesRow(name: "本店", netSales: 5_380_000),
                    StoreSalesRow(name: "駅前店", netSales: 4_210_000),
                    StoreSalesRow(name: "空港店", netSales: nil),
                ]),
                .receivables: .number(.forbiddenMetric),
            ]
        )
        .padding()
    }
    .background(Color(.systemGroupedBackground))
}
