import SwiftUI

struct WorkReportView: View {
    @State private var model: WorkReportModel
    let tenant: Tenant
    let target: WorkReportTarget?
    @Environment(\.dismiss) private var dismiss

    init(tenant: Tenant, client: FeatureClient, user: String, target: WorkReportTarget? = nil) {
        self.target = target
        self.tenant = tenant
        _model = State(initialValue: WorkReportModel(client: client, user: user))
    }

    var body: some View {
        NavigationStack {
            Group {
                switch model.load {
                case .noSite:
                    ProblemView(message: "日報を入力できるお店がありません。管理者にお店の担当を設定してもらってください。") {
                        await model.start(target: target)
                    }
                case .forbidden:
                    ProblemView(message: "日報を入力する権限がありません。管理者に確認してください。") { await model.start(target: target) }
                case .failed:
                    ProblemView(message: "日報を読めませんでした。電波の良い所でもう一度お試しください。") { await model.start(target: target) }
                case .loading where model.sites.isEmpty:
                    ProgressView("読み込み中…")
                case .loading, .ready:
                    WorkReportForm(model: model)
                }
            }
            .navigationTitle("日報")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if target != nil {
                    ToolbarItem(placement: .confirmationAction) { Button("閉じる") { dismiss() } }
                } else {
                    AccountMenu(tenant: tenant)
                }
            }
        }
        .task { if model.entry == nil { await model.start(target: target) } }
    }
}

private struct WorkReportForm: View {
    @Bindable var model: WorkReportModel
    @FocusState private var focused: Bool

    var body: some View {
        Form {
            target
            if model.conflict {
                Section {
                    Text("ほかの人がこの日報を更新しました。いま見えているのは、あなたの入力です。このまま保存すると、あなたの入力に替わります。")
                        .font(.subheadline)
                    Button("更新された内容に替える") { model.useSaved() }
                }
            }
            if let entry = model.entry {
                amounts(entry.template)
                Section("メモ") {
                    TextField("気づいたこと（なくてもよい）", text: $model.form.note, axis: .vertical)
                        .lineLimit(2...6)
                        .focused($focused)
                        .disabled(!model.canEdit)
                }
                if !model.attachments.isEmpty {
                    Section("添付") {
                        ForEach(model.attachments, id: \.receiptId) { Text($0.fileName ?? "添付した資料") }
                    }
                }
                submit(entry.template)
            } else {
                ProgressView("読み込み中…").frame(maxWidth: .infinity)
            }
        }
        .disabled(model.saving)
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await model.start() }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("閉じる") { focused = false }
            }
        }
    }

    @ViewBuilder
    private var target: some View {
        Section {
            if model.sites.count > 1 {
                Picker("お店", selection: Binding(
                    get: { model.siteId }, set: { id in Task { await model.selectSite(id) } }
                )) {
                    ForEach(model.sites) { Text($0.name).tag($0.id) }
                }
            } else {
                LabeledContent("お店", value: model.site?.name ?? "")
            }
            if let day = FieldDay.date(ymd: model.businessDate) {
                DayStepper(day: day, latest: model.site.flatMap { FieldDay.date(ymd: $0.currentBusinessDate) }) { next in
                    Task { await model.selectDate(FieldDay.ymd(next)) }
                }
                .buttonStyle(.borderless)
            }
            if let templates = model.site?.templates, templates.count > 1 {
                Picker("報告の種類", selection: Binding(
                    get: { model.templateKey }, set: { key in Task { await model.selectTemplate(key) } }
                )) {
                    ForEach(templates, id: \.key) { Text($0.name).tag($0.key) }
                }
            }
            if let report = model.report {
                LabeledContent("状態", value: report.statusLabel)
                if report.status == "returned", let reason = report.revisions.last?.decisionReason?.nilIfEmpty {
                    Text("差戻しの理由：\(reason)").font(.subheadline).foregroundStyle(.red)
                }
            }
        }
    }

    private func amounts(_ template: ReportTemplate) -> some View {
        Section {
            ForEach(template.items) { item in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.label) + Text(item.required ? " 必須" : "").font(.caption).foregroundColor(.red)
                        if let hint = item.hint {
                            Text(hint).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                    TextField(item.isCount ? "—" : "0", text: Binding(
                        get: { model.form.amounts[item.id] ?? "" },
                        set: { model.form.amounts[item.id] = $0 }
                    ))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .frame(width: 110)
                    .focused($focused)
                    .disabled(!model.canEdit)
                    .accessibilityLabel(item.label)
                    Text(item.isCount ? "" : "円").foregroundStyle(.secondary)
                }
            }
            LabeledContent("純売上") {
                Text(Formatters.jpy(Double(model.form.measures(template).netSales)))
                    .font(.headline)
                    .monospacedDigit()
            }
        } header: {
            Text(template.name)
        }
    }

    @ViewBuilder
    private func submit(_ template: ReportTemplate) -> some View {
        Section {
            // 結果は押した所のすぐ上に出す。下に出すとタブに隠れる。
            if let message = model.message {
                Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            }
            if let failure = model.failure { Text(failure).foregroundStyle(.red) }
            if model.canEdit {
                Button {
                    focused = false
                    Task { await model.save(submit: true) }
                } label: {
                    Text(model.saving ? "送信中…" : "提出する").font(.headline).frame(maxWidth: .infinity)
                }
                Button("下書きを保存") {
                    focused = false
                    Task { await model.save(submit: false) }
                }
                .frame(maxWidth: .infinity)
            } else {
                Text("提出した日報を直すときは、パソコンの Field で取り下げるか訂正してください。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
