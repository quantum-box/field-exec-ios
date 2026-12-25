import SwiftUI

/// ファイルと同じ列と行を 10 店ずつ表示する。幅が足りない日報は店舗ごとに上から読む。
struct DashboardTableCard: View {
    let section: DashboardSection
    let onReport: ((WorkReportTarget) -> Void)?
    @State private var page = 0
    private let size = 10

    var body: some View {
        CardShell(title: section.title, when: section.when, combine: false) {
            ForEach(section.lines, id: \.self) { Quiet($0) }
            if !section.columns.isEmpty {
                if section.rows.first?.target != nil {
                    ViewThatFits(in: .horizontal) {
                        table
                        reportsByStore
                    }
                } else {
                    ScrollView(.horizontal) { table.padding(.bottom, 5) }
                }
                if section.rows.count > size {
                    HStack {
                        Button("前へ") { page -= 1 }.disabled(indices.lowerBound == 0)
                        Spacer()
                        Text("\(indices.lowerBound + 1)〜\(indices.upperBound) / \(section.rows.count) 件")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("次へ") { page += 1 }.disabled(indices.upperBound >= section.rows.count)
                    }
                    .font(.footnote)
                    .frame(minHeight: 44)
                }
            }
        }
        .onChange(of: section.when) { _, _ in page = 0 }
        .onChange(of: section.rows.count) { _, _ in page = 0 }
    }

    private var table: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 0) {
            GridRow {
                ForEach(section.columns.indices, id: \.self) { i in
                    Text(section.columns[i])
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .gridColumnAlignment(alignment(i))
                }
            }
            .frame(minHeight: 34)
            ForEach(indices, id: \.self) { index in
                Divider().gridCellUnsizedAxes(.horizontal)
                let row = section.rows[index]
                GridRow {
                    ForEach(row.cells.indices, id: \.self) { column in
                        let cell = row.cells[column]
                        if column == 0, row.target != nil {
                            storeName(row)
                        } else {
                            value(cell)
                                .frame(maxWidth: cell.display.count > 18 ? 260 : nil, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityLabel("\(section.columns[column]) \(cell.display)")
                        }
                    }
                }
                .font(.subheadline.weight(row.emphasis ? .semibold : .regular))
                .monospacedDigit()
                .frame(minHeight: 40)
            }
        }
        .fixedSize()
    }

    private var reportsByStore: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(indices, id: \.self) { index in
                let row = section.rows[index]
                Divider().padding(.top, 6)
                storeName(row).font(.headline)
                ForEach(row.cells.indices.dropFirst(), id: \.self) { column in
                    let label = Text(section.columns[column]).foregroundStyle(.secondary)
                    let text = value(row.cells[column])
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline) {
                            label.fixedSize()
                            Spacer(minLength: 12)
                            text.fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            label
                            text
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .font(.subheadline)
        .monospacedDigit()
    }

    @ViewBuilder private func storeName(_ row: DashboardRow) -> some View {
        if let name = row.cells.first?.display {
            if let target = row.target, let onReport {
                Button(name) { onReport(target) }
                    .frame(minHeight: 44)
                    .accessibilityHint("この店舗の日報を開く")
            } else {
                Text(name)
            }
        }
    }

    private func value(_ cell: DashboardCell) -> some View {
        Text(cell.display).foregroundStyle(cell.display == "未入力" ? Color.secondary : .primary)
    }

    private func alignment(_ index: Int) -> HorizontalAlignment {
        // 値の無い「—」は文字なので、列のどの行も文字のときだけ左にそろえる。
        let text = !section.rows.isEmpty && section.rows.allSatisfy { row in
            if case .text = row.cells[index] { return true }
            return false
        }
        return text || index == 0 ? .leading : .trailing
    }

    private var indices: Range<Int> {
        let first = min(page, max(0, section.rows.count - 1) / size) * size
        return first..<min(first + size, section.rows.count)
    }
}
