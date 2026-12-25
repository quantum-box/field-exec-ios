import SwiftUI

/// 会社を選んだあとの画面。管理者がこの人に出すと決めた画面だけをタブに並べる。
struct MainView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: FeaturesModel?
    @State private var selection: String?
    @State private var openedMore: AppFeature?
    let tenant: Tenant

    var body: some View {
        Group {
            switch model?.load ?? .loading {
            case .loading:
                ProgressView("読み込み中…")
            case .failed:
                notice("画面を読み込めませんでした", "電波の良い所でもう一度お試しください。", "wifi.exclamationmark")
            case let .ready(features) where features.isEmpty:
                notice(
                    "使える画面がまだありません",
                    "管理者に、Field の「スマホアプリ」の設定で、あなたに出す画面を選んでもらってください。",
                    "rectangle.dashed"
                )
            case let .ready(features):
                if features.count == 1 {
                    screen(features[0])
                } else {
                    tabs(features)
                }
            }
        }
        .task {
            guard model == nil else { return }
            let model = FeaturesModel(
                http: app.http,
                tenant: app.headers(for: tenant),
                onSessionExpired: { [app] in app.sessionExpired() }
            )
            self.model = model
            await model.refresh()
            guard case let .ready(features) = model.load else { return }
            showRequestedReport(features)
            startNotifications(features)
        }
        .onChange(of: app.reportRequest) { _, request in
            guard request != nil, case let .ready(features) = model?.load else { return }
            showRequestedReport(features)
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, let model else { return }
            Task { await model.refreshIfStale() }
        }
    }

    private func tabs(_ features: [AppFeature]) -> some View {
        let (shown, more) = AppFeature.tabs(features)
        // 開いていた画面を管理者が外したら、先頭に戻す。
        let tags = shown.map(\.id) + (more.isEmpty ? [] : [Self.moreTag])
        let current = selection.flatMap { tags.contains($0) ? $0 : nil } ?? tags[0]
        return TabView(selection: Binding(get: { current }, set: { selection = $0 })) {
            ForEach(shown) { feature in
                screen(feature)
                    .tabItem { label(feature) }
                    .tag(feature.id)
            }
            if !more.isEmpty {
                moreScreens(more)
                    .tabItem { Label("その他", systemImage: "ellipsis") }
                    .tag(Self.moreTag)
            }
        }
    }

    private static let moreTag = "more"

    /// 通知から開いたとき、ダッシュボードに切り替える。
    private func showRequestedReport(_ features: [AppFeature]) {
        guard app.reportRequest != nil else { return }
        guard features.contains(.executiveDashboard) else {
            app.reportRequest = nil
            return
        }
        let (_, more) = AppFeature.tabs(features)
        if more.contains(.executiveDashboard) {
            selection = Self.moreTag
            openedMore = .executiveDashboard
        } else {
            selection = AppFeature.executiveDashboard.id
        }
    }

    /// 集計が届いたことを知らせる通知は、レポートかダッシュボードを見る人にだけ聞く。
    private func startNotifications(_ features: [AppFeature]) {
        guard !app.isDemo, let accountId = app.accountId,
              features.contains(.executiveDashboard)
        else { return }
        let client = FeatureClient(
            http: app.http, tenant: app.headers(for: tenant), onSessionExpired: {}
        )
        Task { await PushCenter.shared.open(accountId: accountId, client: client) }
    }

    private func label(_ feature: AppFeature) -> some View {
        Label(model?.title(of: feature) ?? feature.title, systemImage: feature.systemImage)
    }

    /// タブに入り切らない画面の一覧。選ぶとその画面に替わり、左上の「その他」で戻る。
    @ViewBuilder
    private func moreScreens(_ features: [AppFeature]) -> some View {
        if let opened = openedMore, features.contains(opened) {
            screen(opened)
                .environment(\.openedMore, $openedMore)
        } else {
            NavigationStack {
                List(features) { feature in
                    Button { openedMore = feature } label: { label(feature) }
                }
                .navigationTitle("その他")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { AccountMenu(tenant: tenant) }
            }
        }
    }

    @ViewBuilder
    private func screen(_ feature: AppFeature) -> some View {
        let client = FeatureClient(
            http: app.http,
            tenant: app.headers(for: tenant),
            onSessionExpired: { [app] in app.sessionExpired() }
        )
        switch feature {
        case .executiveDashboard, .reports:
            if let model {
                DashboardView(tenant: tenant, client: client, features: model, selectedId: app.lastDashboard(for: tenant))
                    .id(model.access)
            }
        case .timecard: TimecardView(tenant: tenant, client: client)
        case .myShifts: ShiftsView(tenant: tenant, client: client)
        case .workReports: WorkReportView(tenant: tenant, client: client, user: app.email ?? "")
        case .reservations: ReservationsView(tenant: tenant, client: client)
        }
    }

    private func notice(_ title: String, _ text: String, _ image: String) -> some View {
        NavigationStack {
            ContentUnavailableView {
                Label(title, systemImage: image)
            } description: {
                Text(text)
            } actions: {
                Button("もう一度読む") { Task { await model?.refresh() } }
                    .buttonStyle(.bordered)
            }
            .toolbar { AccountMenu(tenant: tenant) }
        }
    }
}

extension EnvironmentValues {
    /// 「その他」から開いた画面にだけある。空にすると一覧に戻る。
    @Entry var openedMore: Binding<AppFeature?>?
}

/// どの画面の右上にもある、会社の切り替えとサインアウト。「その他」から開いた画面では、左上に戻るボタンも出す。
struct AccountMenu: ToolbarContent {
    @Environment(AppModel.self) private var app
    @Environment(\.openedMore) private var openedMore
    let tenant: Tenant

    var body: some ToolbarContent {
        if let openedMore {
            ToolbarItem(placement: .topBarLeading) {
                Button("その他", systemImage: "chevron.left") { openedMore.wrappedValue = nil }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            AccountMenuButton(tenant: tenant)
        }
    }
}

/// 右上の人のマーク。いまの会社と人、アカウントの切り替え・追加、会社の切り替え、サインアウト。
/// 会社を選ぶ画面と、会社を選んだあとのどの画面でも、これ 1 つを使う。
struct AccountMenuButton: View {
    @Environment(AppModel.self) private var app
    /// 会社を選ぶ前なら nil。
    let tenant: Tenant?

    var body: some View {
        Menu {
            Section {
                if let tenant { Text(tenant.name) }
                if let email = app.email { Text(email) }
            }
            if !app.isDemo {
                Section("アカウント") {
                    ForEach(app.accounts) { account in
                        Button {
                            app.switchAccount(to: account.id)
                        } label: {
                            if account.id == app.accountId {
                                Label(account.email, systemImage: "checkmark")
                            } else {
                                Text(account.email)
                            }
                        }
                        .disabled(account.id == app.accountId)
                    }
                    Button("アカウントを追加", systemImage: "person.crop.circle.badge.plus") {
                        Task { await app.signIn(adding: true) }
                    }
                    .disabled(app.signingIn)
                    // サインインしたままの端末でも、打ち合わせでデモの会社を見せられるようにする。
                    if !app.accounts.contains(where: \.isPublicDemo) {
                        Button("デモの会社で試す", systemImage: "play.circle") {
                            Task { await app.signInWithPublicDemo() }
                        }
                        .disabled(app.signingIn)
                    }
                }
            }
            Section {
                if tenant != nil {
                    Button("会社を切り替える", systemImage: "building.2") { app.switchTenant() }
                }
                Button(signOutTitle, systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                    Task { await app.signOut() }
                }
            }
        } label: {
            Image(systemName: app.accounts.count > 1 ? "person.2.circle" : "person.crop.circle")
                .accessibilityLabel("アカウント")
        }
    }

    /// アカウントが 2 つ以上あるときは、どれから出るのかを書く。
    private var signOutTitle: String {
        guard app.accounts.count > 1, let email = app.email else { return "サインアウト" }
        return "\(email) からサインアウト"
    }
}

/// 読めなかったときの案内。理由と、もう一度読むボタン。
struct ProblemView: View {
    let message: String
    let retry: () async -> Void

    var body: some View {
        ContentUnavailableView {
            Label("表示できません", systemImage: "exclamationmark.circle")
        } description: {
            Text(message)
        } actions: {
            Button("もう一度読む") { Task { await retry() } }
                .buttonStyle(.bordered)
        }
    }
}
