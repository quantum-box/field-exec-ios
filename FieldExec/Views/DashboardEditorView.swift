import SwiftUI

struct DashboardEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model: DashboardEditor
    @State private var removingReport = false
    @State private var showFailure = false
    let onSave: (String) -> Void

    init(target: DashboardEditorTarget, client: FeatureClient, email: String?, onSave: @escaping (String) -> Void) {
        _model = State(initialValue: DashboardEditor(target: target, client: client, email: email))
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Group {
                if model.loaded {
                    form
                } else if let failure = model.failure {
                    ProblemView(message: failure) { await model.load() }
                } else {
                    ProgressView("設定を読み込み中…")
                }
            }
            .navigationTitle(model.target.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }.disabled(model.saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        Task {
                            if let id = await model.save() { onSave(id) }
                            else { showFailure = model.failure != nil }
                        }
                    }
                    .disabled(!model.loaded || model.saving || model.problem != nil)
                }
            }
        }
        .interactiveDismissDisabled(model.saving)
        .alert("保存できませんでした", isPresented: $showFailure) {} message: {
            Text(model.failure ?? "")
        }
        .confirmationDialog("日報のカードとExcelのひな形を外しますか？", isPresented: $removingReport, titleVisibility: .visible) {
            Button("カードとひな形を外す", role: .destructive) {
                if let index = model.draft.cards.firstIndex(of: "work-report") { model.removeCard(index) }
            }
        } message: {
            Text("ダッシュボードを保存すると、ひな形とセルの設定が削除されます。日報の数字は残ります。")
        }
        .task { if !model.loaded { await model.load() } }
    }

    private var form: some View {
        @Bindable var model = model
        return Form {
            Section("名前と日付") {
                TextField("ダッシュボードの名前", text: $model.draft.name)
                Picker("最初に表示", selection: $model.draft.openOn) {
                    Text("今日").tag("today")
                    Text("昨日").tag("yesterday")
                    Text("先月末").tag("lastMonthEnd")
                }
                Picker("履歴に並べる日", selection: $model.draft.reportDates) {
                    Text("毎日").tag("daily")
                    Text("月末のみ").tag("monthEnd")
                }
            }
            if model.workbookEnabled {
                Section {
                    NavigationLink {
                        DashboardWorkbookView(model: model)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label("日報のExcelひな形", systemImage: "tablecells")
                            if let workbook = model.workbook {
                                Text("\(workbook.name) ・ 入力先\(workbook.rows.count)個")
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                } footer: {
                    Text("いつものExcelを選ぶか、見本を試せます。登録すると、日報の数字を入れたExcelとPDFを開けます。")
                }
            }
            Section {
                ForEach(Array(model.draft.layout.enumerated()), id: \.element.key) { index, card in
                    HStack {
                        cardLink(card)
                        Spacer()
                        moveButtons(index, count: model.draft.cards.count, name: card.title) {
                            model.draft.cards.swapAt(index, $0)
                        }
                        Button {
                            if card.key == "work-report", model.workbook != nil { removingReport = true }
                            else { model.removeCard(index) }
                        } label: {
                            Image(systemName: "minus.circle").foregroundStyle(.red)
                        }
                        .accessibilityLabel("\(card.title)を外す")
                        .buttonStyle(.borderless)
                    }
                }
                addCard
                if case .new = model.target {
                    NavigationLink {
                        DashboardTemplateView(model: model)
                    } label: {
                        Label(model.workbookEnabled ? "表の見出しからカードを作る" : "ふだんの表から作る", systemImage: "doc.text")
                    }
                }
            } header: {
                Text("カード　\(model.draft.cards.count) / 12")
            } footer: {
                Text(model.workbook == nil
                     ? "この順に画面とPDF・Excelに並びます。日報と自分で作った表は名前をタップすると列を変更できます。"
                     : "画面にはこの順に並びます。日報のPDF・Excelは、ひな形の書式とセルの設定を使います。")
            }
            Section {
                NavigationLink {
                    people
                } label: {
                    LabeledContent("見る人", value: "\(model.draft.viewerUserIds.count)人")
                }
                NavigationLink {
                    stores
                } label: {
                    LabeledContent("見せる店舗", value: model.draft.siteIds.isEmpty ? "すべて" : "\(model.draft.siteIds.count)店")
                }
            } header: {
                Text("共有")
            } footer: {
                if case .duplicate = model.target {
                    Text(model.workbookEnabled ? "共有相手とExcelのひな形は引き継ぎません。" : "元のダッシュボードの共有相手は引き継ぎません。")
                }
                Text(model.draft.viewerUserIds.isEmpty
                     ? "見る人を選ぶまで共有されません。"
                     : "数字は見る人の権限で読みます。店舗の選択は日報と店舗別の数字に適用されます。")
            }
            if let message = model.problem {
                Text(message).foregroundStyle(.red)
            }
        }
        .disabled(model.saving)
    }

    @ViewBuilder
    private func cardLink(_ card: DashboardCard) -> some View {
        @Bindable var model = model
        switch card {
        case .workReport:
            NavigationLink {
                let report = Binding<DashboardWorkReport>(
                    get: { model.draft.workReport ?? .standard },
                    set: { model.draft.workReport = $0 }
                )
                DashboardColumns(title: report.title, columns: report.columns)
            } label: { Text(card.title) }
        case .table(let table) where table.id.hasPrefix("table-"):
            if let index = model.draft.tables.firstIndex(where: { $0.id == table.id }) {
                NavigationLink {
                    let table = $model.draft.tables[index]
                    DashboardColumns(title: table.title, columns: table.columns, period: table.period)
                } label: { Text(card.title) }
            }
        default: Text(card.title)
        }
    }

    private var addCard: some View {
        Menu {
            if !model.draft.cards.contains("work-report") {
                Button("日報", systemImage: "doc.text") {
                    model.draft.workReport = .standard
                    model.draft.cards.append("work-report")
                }
            }
            Button("店舗別の表を作る", systemImage: "tablecells") { model.draft.addTable() }
                .disabled(model.draft.tables.count >= 6)
            Menu("店舗別の表") {
                ForEach(DashboardTable.presets) { table in
                    Button(table.title) { model.draft.cards.append(table.id) }
                        .disabled(model.draft.cards.contains(table.id))
                }
            }
            ForEach([true, false], id: \.self) { store in
                Menu(store ? "店舗の数字" : "会社の数字") {
                    ForEach(ExecutiveCardID.allCases, id: \.self) { id in
                        let source = ExecutiveCardLoader.source(of: id)
                        if store == (source == .storePl || source == .dailyFlash) {
                            Button(id.definition.title) { model.draft.cards.append(id.rawValue) }
                                .disabled(model.draft.cards.contains(id.rawValue))
                        }
                    }
                }
            }
        } label: {
            Label("カードを追加", systemImage: "plus.circle")
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .disabled(model.draft.cards.count >= 12)
    }

    private var people: some View {
        @Bindable var model = model
        return List {
            ForEach(model.members) { member in
                Toggle(isOn: selected(member.id, in: $model.draft.viewerUserIds)) {
                    VStack(alignment: .leading) {
                        Text(member.label)
                        if let email = member.email, email != member.label {
                            Text(email).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if model.draft.viewerUserIds.contains(where: { id in !model.members.contains { $0.id == id } }) {
                Text("一覧にない人の共有設定はそのまま保存します。").font(.footnote)
            }
        }
        .navigationTitle("見る人")
    }

    private var stores: some View {
        @Bindable var model = model
        return List {
            if let sites = model.sites {
                Section {
                    ForEach(sites) { site in
                        Toggle(site.name, isOn: selected(site.id, in: $model.draft.siteIds))
                    }
                } footer: {
                    Text("何も選ばない場合は、見る人が閲覧できるすべての店舗を表示します。")
                }
                if model.draft.siteIds.contains(where: { id in !sites.contains { $0.id == id } }) {
                    Text("一覧にない店舗の設定はそのまま保存します。").font(.footnote)
                }
            } else {
                Text("店舗を読み込めませんでした。現在の設定を保ちます。")
            }
        }
        .navigationTitle("見せる店舗")
    }

    private func selected(_ id: String, in values: Binding<[String]>) -> Binding<Bool> {
        Binding(get: { values.wrappedValue.contains(id) }, set: { on in
            values.wrappedValue.removeAll { $0 == id }
            if on { values.wrappedValue.append(id) }
        })
    }
}

private struct DashboardColumns: View {
    @Binding var title: String
    @Binding var columns: [DashboardColumn]
    var period: Binding<String>?
    var choices: [DashboardColumn] {
        if let period {
            return DashboardColumn.storeChoices.filter { period.wrappedValue != "day" || !$0.monthly }
        }
        return DashboardWorkReport.choices
    }

    var body: some View {
        Form {
            Section("表の名前") {
                TextField("表の名前", text: $title)
                if let period {
                    Picker("期間", selection: period) {
                        Text("その日だけ").tag("day")
                        Text("月初から").tag("mtd")
                    }
                }
            }
            Section {
                ForEach(Array(columns.enumerated()), id: \.element.key) { index, column in
                    HStack {
                        VStack(alignment: .leading) {
                            let label = choices.first { $0.key == column.key }?.label ?? column.label
                            Text(label).font(.caption).foregroundStyle(.secondary)
                            TextField("見出し", text: $columns[index].label)
                                .accessibilityLabel("\(label)の見出し")
                                .textFieldStyle(.roundedBorder)
                        }
                        moveButtons(index, count: columns.count, name: column.label) { columns.swapAt(index, $0) }
                        if column.key != "status" {
                            Button { columns.remove(at: index) } label: {
                                Image(systemName: "minus.circle").foregroundStyle(.red)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("\(column.label)を外す")
                        }
                    }
                }
                let available = choices.filter { choice in !columns.contains { $0.key == choice.key } }
                if !available.isEmpty && columns.count < 30 {
                    Menu {
                        ForEach(available) { column in
                            Button(column.label) { columns.append(column) }
                        }
                    } label: {
                        Label("列を追加", systemImage: "plus.circle")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                }
            } header: {
                Text("店舗名の右に並べる列")
            } footer: {
                Text(period == nil ? "確認待ちの報告がわかるように、提出状況は必ず表示します。" : "金額は円、率は％で表示します。")
            }
        }
        .navigationTitle("列と見出し")
    }
}

@MainActor @ViewBuilder
private func moveButtons(_ index: Int, count: Int, name: String, swap: @escaping (Int) -> Void) -> some View {
    Button { swap(index - 1) } label: { Image(systemName: "arrow.up").frame(minWidth: 28, minHeight: 44) }
        .accessibilityLabel("\(name)を上へ").buttonStyle(.borderless).disabled(index == 0)
    Button { swap(index + 1) } label: { Image(systemName: "arrow.down").frame(minWidth: 28, minHeight: 44) }
        .accessibilityLabel("\(name)を下へ").buttonStyle(.borderless).disabled(index + 1 >= count)
}
