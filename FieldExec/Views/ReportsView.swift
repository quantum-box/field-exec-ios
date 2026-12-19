import PDFKit
import QuickLook
import SwiftUI

/// レポートのタブで開いた先。
enum ReportRoute: Hashable {
    case days(ReportSource)
    case file(ReportSource, ReportDay)
}

/// 管理者が作ったダッシュボードの表と、店舗別の日次PLを、いつもの PDF・Excel の形で見る画面。
/// 表のあるダッシュボードが無ければ、日付の一覧から始める。
struct ReportsView: View {
    @Environment(AppModel.self) private var app
    @State private var sources: ReportSourcesModel
    @State private var route: [ReportRoute] = []
    let tenant: Tenant

    init(tenant: Tenant, client: FeatureClient) {
        self.tenant = tenant
        _sources = State(initialValue: ReportSourcesModel(client: client))
    }

    var body: some View {
        NavigationStack(path: $route) {
            Group {
                switch sources.sources {
                case nil: ProgressView("読み込み中…")
                case let list? where list == [.whole]: ReportDaysView(source: .whole, client: sources.client)
                case let list?: picker(list)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("レポート")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { AccountMenu(tenant: tenant) }
            .navigationDestination(for: ReportRoute.self) { route in
                switch route {
                case let .days(source):
                    ReportDaysView(source: source, client: sources.client)
                        .navigationTitle(source.name)
                        .navigationBarTitleDisplayMode(.inline)
                case let .file(source, day):
                    ReportFileView(day: day, source: source, client: sources.client)
                }
            }
        }
        .onChange(of: route) { _, route in
            // ファイルを見ていないときは、端末に残さない。
            if case .file = route.last { return }
            ReportFiles.shared.clear()
        }
        .onDisappear { ReportFiles.shared.clear() }
        .task { await sources.refresh() }
        // 通知から開いたときは、その日の店舗別の日次PLをすぐ出す。
        .task(id: app.reportRequest?.businessDate) { openRequestedDay() }
    }

    private func openRequestedDay() {
        guard let ymd = app.reportRequest?.businessDate else { return }
        app.reportRequest = nil
        route = [.file(.whole, ReportDay(ymd: ymd, sales: nil))]
    }

    private func picker(_ list: [ReportSource]) -> some View {
        List {
            Section {
                ForEach(list) { source in
                    NavigationLink(value: ReportRoute.days(source)) {
                        Label(source.name, systemImage: source.dashboardId == nil ? "tablecells" : "doc.text")
                    }
                }
            } footer: {
                Text("管理者が作ったダッシュボードの表を、日ごとに PDF・Excel で見られます。")
            }
        }
        .refreshable { await sources.refresh() }
    }
}

/// 1 か月分の日付。押した日の PDF を開く。
struct ReportDaysView: View {
    @State private var model: ReportsModel

    init(source: ReportSource, client: FeatureClient) {
        _model = State(initialValue: ReportsModel(client: client, source: source))
    }

    var body: some View {
        VStack(spacing: 0) {
            monthBar
            Group {
                switch model.load {
                case .loading: ProgressView("読み込み中…")
                case let .problem(problem): ProblemView(message: problem.message) { await model.refresh() }
                case let .ready(days): list(days)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task { await model.refresh() }
    }

    private var monthBar: some View {
        HStack {
            Button { Task { await model.show(monthsFromCurrent: -1) } } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }
            .accessibilityLabel(model.source.dates == .monthEnd ? "前の 12 か月" : "前の月")
            Spacer()
            Text(model.periodLabel).font(.headline).monospacedDigit()
            Spacer()
            Button { Task { await model.show(monthsFromCurrent: 1) } } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }
            .accessibilityLabel(model.source.dates == .monthEnd ? "次の 12 か月" : "次の月")
            .disabled(!model.hasNextMonth)
        }
        .padding(.horizontal, 8)
    }

    private func list(_ days: [ReportDay]) -> some View {
        List {
            // ダッシュボードは上の題に名前が出ているので、見出しは全部の数字のときだけ。
            Section(model.source.dashboardId == nil ? model.title : "") {
                ForEach(days) { day in
                    NavigationLink(value: ReportRoute.file(model.source, day)) { ReportDayRow(day: day) }
                }
            }
        }
        .refreshable { await model.refresh() }
    }
}

struct ReportDayRow: View {
    let day: ReportDay

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(day.label)
            Spacer()
            if day.monthly {
                Text("月末までの数字").font(.footnote).foregroundStyle(.secondary)
            } else if let sales = day.sales {
                Text(Formatters.jpy(Double(sales))).monospacedDigit()
            } else {
                Text("売上の入力なし").font(.footnote)
            }
        }
        .foregroundStyle(day.sales == nil && !day.monthly ? .secondary : .primary)
        .accessibilityElement(children: .combine)
    }
}

/// 1 日分のレポート。店舗別の日次PLは、まずスマホで読む表を出し、上で PDF に切り替えられる。
/// PDF はつまんで拡大でき、共有と Excel で開くことができる。ダッシュボードは PDF だけ。
struct ReportFileView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case table = "表"
        case pdf = "PDF"
        var id: String { rawValue }
    }

    @State private var model: ReportFileModel
    @State private var mode: Mode
    let day: ReportDay
    let source: ReportSource
    let client: FeatureClient

    init(day: ReportDay, source: ReportSource = .whole, client: FeatureClient) {
        self.day = day
        self.source = source
        self.client = client
        _model = State(initialValue: ReportFileModel(client: client, day: day, source: source))
        // 月末だけの一覧から開いたときも、表はその日の数字で出す。
        _mode = State(initialValue: source.dashboardId == nil ? .table : .pdf)
    }

    private var hasTable: Bool { source.dashboardId == nil }

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            if hasTable {
                Picker("見せ方", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            Group {
                switch mode {
                case .table: StoreDailyPlView(client: client, ymd: day.ymd)
                case .pdf: pdf
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle(day.label)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { Task { await model.openExcel() } } label: {
                    if model.readingExcel {
                        ProgressView()
                    } else {
                        Label("Excel で見る", systemImage: "tablecells")
                    }
                }
                .disabled(model.readingExcel)
                if mode == .pdf, case let .ready(url) = model.pdf {
                    ShareLink(item: url) { Label("PDF を送る", systemImage: "square.and.arrow.up") }
                }
            }
        }
        .quickLookPreview($model.excel)
        .alert("Excel を開けません", isPresented: Binding(
            get: { model.excelFailure != nil }, set: { if !$0 { model.excelFailure = nil } }
        )) {} message: { Text(model.excelFailure ?? "") }
    }

    @ViewBuilder
    private var pdf: some View {
        Group {
            switch model.pdf {
            case .loading: ProgressView("読み込み中…")
            case let .problem(problem): ProblemView(message: problem.message) { await model.readPDF() }
            case let .ready(url):
                PDFPages(url: url)
                    .ignoresSafeArea(edges: .bottom)
            }
        }
        // PDF は、PDF に切り替えたときに初めて読む。
        .task {
            if case .ready = model.pdf { return }
            await model.readPDF()
        }
    }
}

/// PDF を縦に並べる。幅に合わせて開き、つまむと 6 倍まで大きくなる。
struct PDFPages: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        let view = FittingPDFView()
        view.displayMode = .singlePageContinuous
        view.backgroundColor = .secondarySystemBackground
        view.document = PDFDocument(url: url)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document?.documentURL != url { view.document = PDFDocument(url: url) }
    }
}

/// 開いたときに、画面の幅に合わせる。幅が変わったら合わせ直す。
final class FittingPDFView: PDFView {
    private var fittedWidth: CGFloat = 0

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.width != fittedWidth, document != nil else { return }
        fittedWidth = bounds.width
        let fit = scaleFactorForSizeToFit
        guard fit > 0 else { return }
        minScaleFactor = fit
        maxScaleFactor = fit * 6
        scaleFactor = fit
    }
}
