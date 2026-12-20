import SwiftUI

/// 同じ行と見出しを画面とファイルで使う。幅の広い表は横に、長い表は 10 行ずつ見る。
struct DashboardTableCard: View {
    let section: DashboardSection
    let onReport: ((WorkReportTarget) -> Void)?
    @State private var page = 0
    private let size = 10

    var body: some View {
        CardShell(title: section.title, when: section.when, combine: false) {
            ForEach(section.lines, id: \.self) { Quiet($0) }
            if !section.columns.isEmpty {
                ScrollView(.horizontal) {
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 0) {
                        GridRow {
                            ForEach(section.columns.indices, id: \.self) { i in
                                Text(section.columns[i])
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .gridColumnAlignment(i == 0 ? .leading : .trailing)
                            }
                        }
                        .frame(minHeight: 34)
                        ForEach(indices, id: \.self) { index in
                            Divider().gridCellUnsizedAxes(.horizontal)
                            let row = section.rows[index]
                            GridRow {
                                ForEach(row.cells.indices, id: \.self) { column in
                                    let cell = row.cells[column]
                                    if column == 0, let target = row.target, let onReport {
                                        Button(cell.display) { onReport(target) }
                                            .frame(minHeight: 44)
                                            .accessibilityHint("この店舗の日報を開く")
                                    } else {
                                        Text(cell.display)
                                            .frame(maxWidth: cell.display.count > 18 ? 260 : nil, alignment: .leading)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .foregroundStyle(cell.display == "未入力" ? Color.secondary : .primary)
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
                    .padding(.bottom, 5)
                }
                if section.rows.count > size {
                    HStack {
                        Button("前へ") { page -= 1 }.disabled(page == 0)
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
    }

    private var indices: Range<Int> {
        let first = min(page, max(0, section.rows.count - 1) / size) * size
        return first..<min(first + size, section.rows.count)
    }
}
