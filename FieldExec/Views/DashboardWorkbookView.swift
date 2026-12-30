import SwiftUI
import UniformTypeIdentifiers

private struct SampleWorkbook: FileDocument {
    static let type = UTType(filenameExtension: "xlsx") ?? UTType(importedAs: "org.openxmlformats.spreadsheetml.sheet")
    static var readableContentTypes: [UTType] { [type] }
    let data: Data

    init(_ data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw DashboardTemplate.FileError.unreadable }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct DashboardWorkbookView: View {
    @Environment(\.dismiss) private var dismiss
    let model: DashboardEditor
    @State private var draft: WorkbookDraft?
    @State private var picking = false
    @State private var picked: URL?
    @State private var importing: WorkbookDraft.Import?
    @State private var sample: SampleWorkbook?
    @State private var downloading = false
    @State private var removing = false
    @State private var failure: String?

    init(model: DashboardEditor) {
        self.model = model
        _draft = State(initialValue: model.workbook)
    }

    private var problem: String? {
        if !model.draft.cards.contains("work-report"), model.draft.cards.count >= 12 {
            return "日報のカードを追加するには、ほかのカードを1枚外してください。"
        }
        return draft?.problem(siteIds: model.draft.siteIds)
    }

    var body: some View {
        Form {
            filePicker
            if let failure { Text(failure).foregroundStyle(.red) }
            if let binding = Binding($draft) {
                Group {
                    summary(binding.wrappedValue)
                    if model.workbook != nil {
                        Button("ひな形を外す", role: .destructive) { removing = true }
                    }
                    if let problem { Text(problem).foregroundStyle(.red) }
                    WorkbookMappings(workbook: binding, sites: model.sites, selected: model.draft.siteIds)
                }
                .disabled(importing != nil || picked != nil)
            }
        }
        .navigationTitle("日報のExcelひな形")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("反映") {
                    model.applyWorkbook(draft)
                    dismiss()
                }
                .disabled(importing != nil || picked != nil || draft == nil || problem != nil)
            }
        }
        .confirmationDialog("ひな形を外して、標準の書式に戻しますか？", isPresented: $removing, titleVisibility: .visible) {
            Button("ひな形を外す", role: .destructive) {
                model.applyWorkbook(nil)
                dismiss()
            }
        } message: {
            Text("ダッシュボードを保存すると、ひな形とセルの設定が削除されます。日報の数字は残ります。")
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [SampleWorkbook.type]) { result in
            do {
                picked = try result.get()
                failure = nil
            } catch { failure = "ファイルを開けませんでした。" }
        }
        .fileExporter(isPresented: $downloading, document: sample, contentType: SampleWorkbook.type, defaultFilename: "営業日報") { result in
            if case .failure = result { failure = "見本のExcelを保存できませんでした。" }
        }
        .task(id: importing) {
            guard let importing else { return }
            await inspect(importing)
        }
    }

    private var filePicker: some View {
        Section {
            Button { picking = true } label: {
                Label(draft == nil ? "Excelを選ぶ" : "別のExcelを選ぶ", systemImage: "folder")
            }
            if let picked {
                Text(picked.lastPathComponent).font(.subheadline)
                Button("Fieldに送って入力先を確認") { importing = .file(picked) }
                Button("選択を取り消す") {
                    self.picked = nil
                    failure = nil
                }
            } else {
                Button { importing = .sample } label: {
                    Label("営業日報の見本を試す", systemImage: "doc.text")
                }
            }
            if importing != nil { ProgressView("入力先を調べています…") }
        } header: {
            Text("ひな形を選ぶ")
        } footer: {
            Text("1 MBまでの.xlsxを使えます。入力先以外の値や非表示のシートも、共有するExcelに残ります。個人情報や前回の実績は送信前に消してください。")
        }
        .disabled(importing != nil)
    }

    private func summary(_ draft: WorkbookDraft) -> some View {
        Section {
            Label(draft.name, systemImage: "tablecells")
                .font(.headline)
            ForEach(draft.sheets, id: \.name) { sheet in
                LabeledContent(sheet.name, value: "数式 \(sheet.formulaCount)個")
            }
            if sample != nil {
                Button("見本のExcelを保存", systemImage: "square.and.arrow.down") { downloading = true }
            }
            ForEach(draft.warnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
            }
        } header: {
            Text("日報の書式")
        } footer: {
            Text("セルの位置を確認し、右上の「反映」を押してからダッシュボードを保存してください。数式のセルには入力できません。結合セルは左上の番地を指定します。")
        }
    }

    private func inspect(_ selection: WorkbookDraft.Import) async {
        defer { importing = nil }
        failure = nil
        do {
            let next = try await WorkbookDraft.inspect(selection, client: model.client)
            try Task.checkCancellation()
            draft = next
            sample = nil
            if case .sample = selection, case .upload(let bytes) = next.source { sample = SampleWorkbook(bytes) }
            picked = nil
        } catch FieldAPIError.unauthorized {
            model.client.onSessionExpired()
        } catch let error as FieldValidationError {
            failure = error.message
        } catch DashboardTemplate.FileError.tooLarge, FieldAPIError.http(413) {
            failure = "1 MB以内のExcelを選んでください。"
        } catch DashboardTemplate.FileError.unreadable, FieldAPIError.http(400) {
            failure = "このファイルを読めませんでした。パスワードのない.xlsxを選んでください。"
        } catch FieldAPIError.forbidden {
            failure = "ひな形の利用設定と管理者の権限を確認してください。"
        } catch {
            if !Task.isCancelled { failure = "Excelを読み込めませんでした。通信状態を確認して、もう一度お試しください。" }
        }
    }
}

private struct WorkbookMappings: View {
    @Binding var workbook: WorkbookDraft
    let sites: [DashboardEditor.Site]?
    let selected: [String]

    private var available: [DashboardEditor.Site] {
        (sites ?? []).filter { selected.isEmpty || selected.contains($0.id) }
    }

    var body: some View {
        Section {
            ForEach($workbook.rows) { $row in
                WorkbookMapping(binding: $row.binding, sheets: workbook.sheets, sites: available) {
                    let id = row.id
                    workbook.rows.removeAll { $0.id == id }
                }
            }
            Menu {
                ForEach(DashboardWorkbook.Field.allCases, id: \.self) { field in
                    Button(field.label) { workbook.add(field) }
                }
            } label: {
                Label("入力先を追加", systemImage: "plus.circle")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .disabled(workbook.rows.count >= 120)
        } header: {
            Text("自動入力するセル　\(workbook.rows.count) / 120")
        } footer: {
            Text("行をタップすると入力先を変更できます。店舗を指定しない場合は、閲覧できる対象店舗の数字を合計します。未入力の数字は空欄になります。")
            if sites == nil { Text("店舗を読み込めませんでした。登録済みの店舗指定は保持します。") }
        }
    }
}

private struct WorkbookMapping: View {
    @Binding var binding: DashboardWorkbook.Binding
    let sheets: [DashboardWorkbook.Sheet]
    let sites: [DashboardEditor.Site]
    let remove: () -> Void
    @State private var expanded = false

    private var siteName: String? {
        guard let id = binding.siteId else { return nil }
        return sites.first { $0.id == id }?.name ?? "一覧にない店舗"
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            Picker("項目", selection: $binding.key) {
                ForEach(DashboardWorkbook.Field.allCases, id: \.self) { key in
                    Text(key.label).tag(key)
                }
            }
            .onChange(of: binding.key) { _, key in
                if key == .businessDate { binding.siteId = nil }
            }
            if sheets.count > 1 {
                Picker("シート", selection: $binding.sheet) {
                    ForEach(sheets, id: \.name) { Text($0.name).tag($0.name) }
                }
            }
            LabeledContent("セル番地") {
                TextField("例 C9", text: $binding.cell)
                    .accessibilityLabel("\(binding.key.label)のセル番地")
                    .textInputAutocapitalization(.characters)
                    .keyboardType(.asciiCapable)
                    .autocorrectionDisabled()
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 160)
            }
            if binding.key != .businessDate {
                Picker("店舗", selection: $binding.siteId) {
                    Text("対象店舗すべて").tag(nil as String?)
                    ForEach(sites) { Text($0.name).tag(Optional($0.id)) }
                    if let id = binding.siteId, !sites.contains(where: { $0.id == id }) {
                        Text("一覧にない店舗").tag(Optional(id))
                    }
                }
            }
            Button("入力先を削除", role: .destructive, action: remove)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent {
                    Text(binding.address.nilIfEmpty ?? "未指定")
                        .font(.body.monospaced())
                        .foregroundStyle(binding.validAddress ? Color.secondary : Color.red)
                } label: {
                    Text(binding.key.label)
                }
                let details = [sheets.count > 1 ? binding.sheet : nil, siteName].compactMap { $0 }
                if !details.isEmpty {
                    Text(details.joined(separator: " ・ ")).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .onAppear { if binding.cell.isEmpty { expanded = true } }
    }
}
