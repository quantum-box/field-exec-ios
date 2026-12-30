import SwiftUI

/// 共有されたカードと、その並びで読む今日の報告を一緒に出す。
struct DashboardView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: DashboardModel
    @State private var clockRevision = 0
    @State private var route: [ReportRoute] = []
    @State private var editor: DashboardEditorTarget?
    @State private var entry: WorkReportTarget?
    let tenant: Tenant

    init(tenant: Tenant, client: FeatureClient, features: FeaturesModel, selectedId: String? = nil) {
        self.tenant = tenant
        _model = State(initialValue: DashboardModel(client: client, features: features, selectedId: selectedId))
    }

    var body: some View {
        NavigationStack(path: $route) {
            content
                .background(Color(.systemGroupedBackground))
                .navigationTitle(model.selected?.name ?? "ダッシュボード")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if model.features.canManageDashboards {
                        ToolbarItem(placement: .topBarTrailing) {
                            Menu {
                                Button("新しく作る", systemImage: "plus") { editor = .new }
                                if let dashboard = model.selected?.dashboard {
                                    Button("この画面を編集", systemImage: "pencil") {
                                        editor = .edit(dashboard.id)
                                    }
                                    Button("複製して作る", systemImage: "doc.on.doc") {
                                        editor = .duplicate(dashboard.id)
                                    }
                                }
                                let others = (model.features.managedDashboards ?? []).filter { $0.id != model.selected?.dashboardId }
                                if !others.isEmpty {
                                    Menu("ほかの画面を編集", systemImage: "list.bullet") {
                                        ForEach(others) { item in
                                            Button(item.name) { editor = .edit(item.id) }
                                        }
                                    }
                                }
                            } label: {
                                Label("ダッシュボードの設定", systemImage: "slider.horizontal.3")
                            }
                        }
                    }
                    AccountMenu(tenant: tenant)
                }
                .navigationDestination(for: ReportRoute.self) { page in
                    switch page {
                    case let .days(source):
                        ReportDaysView(source: source, client: model.client)
                            .navigationTitle(source.name)
                            .navigationBarTitleDisplayMode(.inline)
                    case let .file(source, day, .xlsx):
                        ExcelPreview(day: day, source: source, dashboard: model)
                    case let .file(source, day, format):
                        ReportFileView(day: day, source: source, dashboard: model, initial: format)
                    }
                }
        }
        .sheet(item: $editor) { target in
            DashboardEditorView(target: target, client: model.client, email: app.email) { id in
                model.selectedId = id
                editor = nil
                Task { await model.refresh() }
            }
        }
        .sheet(item: $entry, onDismiss: { Task { await model.read() } }) { target in
            WorkReportView(tenant: tenant, client: model.client, user: app.email ?? "", target: target)
        }
        .onChange(of: route) { old, new in
            if case .file = old.last, old.last != new.last { ReportFiles.shared.clear() }
            if new.isEmpty { Task { await model.refreshAfterWorkbook() } }
        }
        .onChange(of: model.selectedId) { _, id in
            if let id { app.rememberDashboard(id, for: tenant) }
        }
        .onChange(of: model.sources) { _, sources in
            // 共有解除や店舗範囲の変更後に古い書類を開いておかない。
            if let page = route.last {
                switch page {
                case .days(let source), .file(let source, _, _):
                    if !source.isAvailable(in: sources) { route = [] }
                }
            }
        }
        .onDisappear { ReportFiles.shared.clear() }
        .task(id: model.selected) { await model.read(force: false) }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            clockRevision += 1
        }
        .task(id: clockRevision) {
            // 端末の時計が変わったら、日本時間の次の 0 時までの待ち時間も計算し直す。
            if clockRevision > 0 { await model.read(force: false) }
            while !Task.isCancelled {
                do { try await model.waitForNextDay() }
                catch { return }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await model.read(force: false) }
        }
        .task(id: app.reportRequest?.businessDate) {
            guard let ymd = app.reportRequest?.businessDate else { return }
            app.reportRequest = nil
            if let page = model.notificationRoute(date: ymd) { route = [page] }
        }
    }

    private func allCardsMenu(_ source: ReportSource) -> some View {
        Menu {
            Button("今日のPDF", systemImage: "doc.richtext") {
                route.append(.file(source, source.today(), .pdf))
            }
            Button("今日のExcel", systemImage: "tablecells") {
                route.append(.file(source, source.today(), .xlsx))
            }
            Button("過去の報告", systemImage: "calendar") { route.append(.days(source)) }
        } label: {
            Label("ダッシュボード全体を書き出す", systemImage: "square.and.arrow.up")
                .font(.subheadline)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let source = model.selected {
                    if model.sources.count > 1 {
                        DashboardTabs(sources: model.sources, selectedId: source.id) { model.selectedId = $0 }
                    }
                    TodayReportActions(today: model.today, workbookName: source.workbook?.name) { format in
                        route.append(.file(source, source.today(), format))
                    } history: {
                        route.append(.days(source))
                    }
                    if let dashboard = source.dashboard {
                        if source.workbook != nil, dashboard.cards.count > 1 {
                            allCardsMenu(source.allCards)
                        }
                        let day = Text("表示中の営業日　\(model.displayDate)")
                        let time = Text(model.current.map { Formatters.readAt($0.readAt, timeZone: FieldDay.timeZone) } ?? "読み込み中…")
                        ViewThatFits(in: .horizontal) {
                            HStack {
                                day
                                Spacer()
                                time
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                day
                                time
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        ExecutiveCardList(cards: dashboard.cards, values: model.current?.values,
                                          snapshot: model.current,
                                          onReport: model.features.access.submitReports ? { entry = $0 } : nil)
                        if model.features.access.reports && dashboard.hasTables {
                            Button {
                                route.append(.days(source.tableSource))
                            } label: {
                                Label("店舗別の表だけを見る", systemImage: "tablecells")
                            }
                            .frame(minHeight: 44)
                        }
                    } else if source == .whole {
                        Button {
                            route.append(.file(.whole, source.today()))
                        } label: {
                            Label("今日のPLを表で見る", systemImage: "tablecells")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                if model.features.dashboards == nil {
                    ProblemView(message: "ダッシュボードを読めませんでした。") { await model.refresh() }
                } else if model.selected == nil {
                    ContentUnavailableView {
                        Label("ダッシュボードがありません", systemImage: "rectangle.grid.2x2")
                    } description: {
                        Text(model.features.canManageDashboards ? "日報や売上のカードを並べて、見る人を選びます。" :
                                "管理者にダッシュボードの共有を依頼してください。")
                    } actions: {
                        if model.features.canManageDashboards {
                            Button("ダッシュボードを作る") { editor = .new }.buttonStyle(.borderedProminent)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .refreshable { await model.refresh() }
    }
}

struct TodayReportActions: View {
    let today: String
    var workbookName: String?
    let open: (ReportFormat) -> Void
    let history: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    HStack(alignment: .firstTextBaseline, spacing: 8) { heading }
                    Spacer(minLength: 12)
                    historyButton
                }
                HStack {
                    VStack(alignment: .leading, spacing: 2) { heading }
                    Spacer(minLength: 12)
                    historyButton
                }
                VStack(alignment: .leading, spacing: 4) {
                    heading
                    historyButton
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let workbookName {
                Label(workbookName, systemImage: "doc.text")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { formats }
                VStack(spacing: 12) { formats }
            }
            .font(.headline)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 16)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
    }

    private var historyButton: some View {
        Button(action: history) {
            Label("履歴", systemImage: "calendar")
                .font(.subheadline).frame(minHeight: 44)
        }
        .accessibilityLabel("過去の報告")
    }

    @ViewBuilder private var formats: some View {
        Button { open(.pdf) } label: {
            Label("PDF", systemImage: "doc.richtext")
                .fixedSize()
                .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.borderedProminent)
        .accessibilityLabel("\(title)をPDFで見る")
        Button { open(.xlsx) } label: {
            Label("Excel", systemImage: "tablecells")
                .fixedSize()
                .frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("\(title)をExcelで見る")
    }

    private var title: String { workbookName == nil ? "今日の報告" : "今日の日報" }

    @ViewBuilder private var heading: some View {
        Text(title).font(.headline)
        Text(FieldDay.date(ymd: today).map(FieldDay.label) ?? today)
            .font(.subheadline).foregroundStyle(.secondary)
    }
}

/// 共有された配置と、許可されていれば店舗別の日次 PL を横に並べる。
struct DashboardTabs: View {
    let sources: [ReportSource]
    let selectedId: String
    let onSelect: (String) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(sources) { source in
                        let isSelected = source.id == selectedId
                        Button {
                            onSelect(source.id)
                        } label: {
                            Text(source.name)
                                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .foregroundStyle(isSelected ? Color.white : Color.primary)
                                .background(
                                    isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.secondarySystemGroupedBackground)),
                                    in: .capsule
                                )
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .id(source.id)
                    }
                }
            }
            .onChange(of: selectedId, initial: true) { _, value in proxy.scrollTo(value, anchor: .center) }
        }
    }
}
