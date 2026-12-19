import SwiftUI

/// 店舗別の日次PLを、スマホで読みやすい形で見る。Excel の PL 表の 3 つのまとまり
/// （売上・FL・利益）を上で切り替え、会社の合計を先に、店ごとの数字を下に並べる。
struct StoreDailyPlView: View {
    @State private var model: StoreDailyPlModel

    init(client: FeatureClient, ymd: String) {
        _model = State(initialValue: StoreDailyPlModel(client: client, ymd: ymd))
    }

    var body: some View {
        Group {
            switch model.load {
            case .loading: ProgressView("読み込み中…")
            case let .problem(problem): ProblemView(message: problem.message) { await model.refresh() }
            case let .ready(report): StoreDailyPlTable(report: report, block: $model.block)
                .refreshable { await model.refresh() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task {
            if case .ready = model.load { return }
            await model.refresh()
        }
    }
}

/// 読めた 1 日分の表。見本とスナップショットでも使う。
struct StoreDailyPlTable: View {
    let report: StoreDailyPl
    @Binding var block: PlBlock

    var body: some View {
        List {
            Section {
                Picker("表のまとまり", selection: $block) {
                    ForEach(PlBlock.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } footer: {
                Text(block.heading)
            }
            if let total = report.total {
                Section("会社の合計（\(report.sites.count) 店舗）") {
                    PlCard(figures: PlFormat.figures(block, sales: total.sales, fl: total.fl, profit: total.profit))
                }
            }
            Section("店舗ごと") {
                ForEach(report.sites) { site in
                    PlCard(
                        title: site.siteName,
                        figures: PlFormat.figures(block, sales: site.sales, fl: site.fl, profit: site.profit),
                        notes: site.notes ?? []
                    )
                }
            }
            if let notes = report.notes, !notes.isEmpty {
                Section("この表について") {
                    ForEach(notes, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
                }
            }
        }
        .listStyle(.insetGrouped)
    }
}

/// 1 つの店（または合計）の、そのまとまりの数字。先頭の数字を大きく、残りを 2 列で並べる。
struct PlCard: View {
    var title: String?
    let figures: [PlFigure]
    var notes: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(2)
            }
            if let lead = figures.first(where: \.lead) {
                HStack(alignment: .firstTextBaseline) {
                    Text(lead.label).font(.footnote).foregroundStyle(.secondary)
                    Spacer()
                    Text(lead.value)
                        .font(lead.value == PlFormat.missing ? .body : .title2.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(lead.value == PlFormat.missing ? .secondary : .primary)
                }
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], alignment: .leading, spacing: 6) {
                ForEach(figures.filter { !$0.lead }) { figure in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(figure.label).font(.caption2).foregroundStyle(.secondary)
                        Text(figure.value)
                            .font(.callout)
                            .monospacedDigit()
                            .foregroundStyle(color(figure))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            ForEach(notes, id: \.self) { note in
                Label(note, systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func color(_ figure: PlFigure) -> Color {
        if figure.value == PlFormat.missing { return .secondary }
        switch figure.tone {
        case .plain: return .primary
        case .good: return .green
        case .bad: return .red
        }
    }
}
