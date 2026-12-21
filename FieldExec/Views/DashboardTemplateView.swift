import SwiftUI
import UniformTypeIdentifiers

/// ひな形を選んだだけでは送らない。読み取りと、編集画面への反映を別々に確認する。
struct DashboardTemplateView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var model: DashboardEditor
    @State private var picker = false
    @State private var file: URL?
    @State private var reading = false
    @State private var preview: DashboardTemplate?
    @State private var selected = Set<String>()
    @State private var fields: [String: String] = [:]
    @State private var error: String?

    private static let types: [UTType] = [.pdf, .png, .jpeg] +
        ["xlsx", "docx"].compactMap { UTType(filenameExtension: $0) }

    var body: some View {
        Form {
            if model.client.http is DemoFieldHTTP {
                Section("見本") {
                    Text("見本用の書類から作った下書きです。実際のファイルは読み込みません。")
                    Button("見本の下書きを見る") {
                        let sample = DemoFieldHTTP.sampleTemplate
                        selected = Set(available(sample).map(\.key))
                        preview = sample
                    }
                    .disabled(preview != nil)
                }
            } else {
                pickerSection
            }
            if let error { Text(error).foregroundStyle(.red) }
            if let preview { proposal(preview) }
        }
        .navigationTitle("ふだんの表から作る")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: reading) {
            guard reading, let file else { return }
            await read(file)
        }
    }

    private var pickerSection: some View {
        Section {
            Button { picker = true } label: {
                Label(file?.lastPathComponent ?? "ひな形を選ぶ", systemImage: "doc.badge.plus")
            }
            .disabled(reading)
            if let file, preview == nil {
                if reading {
                    ProgressView("読み取り中… 2分ほどかかることがあります。")
                } else {
                    Button("AIで下書きを作る") { reading = true }
                        .accessibilityHint("\(file.lastPathComponent)をFieldに送ります")
                }
            }
        } header: {
            Text("Excel・PDF・Word・画像")
        } footer: {
            Text("「AIで下書きを作る」を押すと、書類をFieldに送り、表の見出しと並びを読み取ります。書式や数式は引き継ぎません。4 MBまでのxlsx・PDF（8ページまで）・docx・PNG・JPEGが使えます。")
        }
        .fileImporter(isPresented: $picker, allowedContentTypes: Self.types) { result in
            do {
                file = try result.get()
                preview = nil
                fields = [:]
                error = nil
            } catch { self.error = "ファイルを開けませんでした。" }
        }
    }

    private func read(_ file: URL) async {
        defer { reading = false }
        error = nil
        do {
            let result = try await DashboardTemplate.read(file, client: model.client)
            try Task.checkCancellation()
            selected = Set(available(result).map(\.key))
            preview = result
        } catch FieldAPIError.unauthorized {
            model.client.onSessionExpired()
        } catch DashboardTemplate.FileError.tooLarge, FieldAPIError.http(413) {
            error = "4 MBまでのファイルを選んでください。"
        } catch DashboardTemplate.FileError.unreadable, FieldAPIError.http(400) {
            error = "この書類を読めませんでした。ファイルの種類やページ数を確認してください。"
        } catch FieldAPIError.forbidden {
            error = "ひな形から下書きを作る権限がありません。"
        } catch {
            if !Task.isCancelled { self.error = "下書きを作れませんでした。時間をおいてもう一度お試しください。" }
        }
    }

    private func available(_ preview: DashboardTemplate) -> [DashboardCard] {
        preview.suggestions.filter { item in
            if case .table = item { return true }
            return !model.draft.cards.contains(item.key)
        }
    }

    @ViewBuilder
    private func proposal(_ preview: DashboardTemplate) -> some View {
        let cards = available(preview)
        let addTables = cards.filter { card in
            if case .table = card { return selected.contains(card.key) }
            return false
        }.count
        let report = preview.report(in: model.draft, matching: fields)
        let addReport = report != nil && !model.draft.cards.contains("work-report")
        let count = model.draft.cards.count + selected.count + (addReport ? 1 : 0)
        let overLimit = count > 12 || model.draft.tables.count + addTables > 6
        if !preview.headings.isEmpty {
            Section {
                NavigationLink {
                    ReportTemplateColumns(headings: preview.headings, fields: $fields)
                } label: {
                    LabeledContent("日報に使う見出し", value: "\(fields.count)列")
                }
                if let report {
                    Text((["店舗"] + report.columns.map(\.label)).joined(separator: "・"))
                        .font(.footnote)
                }
            } footer: {
                Text("書類の見出しに、日報のどの数字やメモを載せるか選べます。")
            }
        }
        Section {
            if cards.isEmpty {
                Text(preview.headings.isEmpty
                     ? "追加できるカードはありません。日報の列は編集画面で選べます。"
                     : "ほかに追加できるカードはありません。日報の見出しだけを反映できます。")
            }
            ForEach(cards, id: \.key) { card in
                Toggle(isOn: Binding(get: { selected.contains(card.key) }, set: { enabled in
                    if enabled { selected.insert(card.key) } else { selected.remove(card.key) }
                })) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(card.title)
                        if case let .table(table) = card {
                            Text(table.columns.map(\.label).joined(separator: "・"))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        } header: {
            Text(preview.name.nilIfEmpty ?? "追加するカード")
        } footer: {
            if !cards.isEmpty {
                Text("いまのカードの後ろに追加します。日付と共有先は変わりません。見出しや並びは保存する前に編集できます。")
            }
        }
        let supported = Set(preview.suggestions.map(\.key))
        let skipped = preview.unsupported.filter { fields[$0] == nil } + preview.cards.filter { !supported.contains($0) }
        if !skipped.isEmpty {
            Section("使わない項目") {
                Text(skipped.joined(separator: "・"))
            }
        }
        if !cards.isEmpty || !preview.headings.isEmpty {
            if overLimit {
                Text("合計でカード12枚、店舗別の表6枚までです。追加する項目を減らしてください。").foregroundStyle(.red)
            }
            Button("選んだ内容を反映") {
                model.draft = preview.applying(selected, to: model.draft, matching: fields)
                dismiss()
            }
            .disabled((selected.isEmpty && report == nil) || overLimit)
        }
    }
}

private struct ReportTemplateColumns: View {
    let headings: [String]
    @Binding var fields: [String: String]

    var body: some View {
        Form {
            Section {
                ForEach(headings, id: \.self) { label in
                    Picker(label, selection: Binding(
                        get: { fields[label] ?? "" },
                        set: { key in
                            if key.isEmpty { fields[label] = nil }
                            else if !fields.values.contains(key) { fields[label] = key }
                        }
                    )) {
                        Text("使わない").tag("")
                        ForEach(DashboardTemplate.choices(for: label, matching: fields)) { column in
                            Text(column.label).tag(column.key)
                        }
                    }
                }
            } footer: {
                Text("同じ項目は一度だけ選べます。別の見出しに移すときは、先に「使わない」に戻してください。選んだ列は日報の先頭に並び、保存前に並べ替えられます。")
            }
        }
        .navigationTitle("日報に使う見出し")
        .navigationBarTitleDisplayMode(.inline)
    }
}
