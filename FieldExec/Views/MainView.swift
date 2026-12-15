import SwiftUI

/// 会社を選んだあとの画面。管理者がこの人に出すと決めた画面だけをタブに並べる。
struct MainView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: FeaturesModel?
    @State private var selection: AppFeature?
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
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, let model else { return }
            Task { await model.refreshIfStale() }
        }
    }

    private func tabs(_ features: [AppFeature]) -> some View {
        // 開いていた画面を管理者が外したら、先頭に戻す。
        let current = selection.flatMap { features.contains($0) ? $0 : nil } ?? features[0]
        return TabView(selection: Binding(get: { current }, set: { selection = $0 })) {
            ForEach(features) { feature in
                screen(feature)
                    .tabItem { Label(model?.title(of: feature) ?? feature.title, systemImage: feature.systemImage) }
                    .tag(feature)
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
        case .executiveDashboard: DashboardView(tenant: tenant)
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

/// どの画面の右上にもある、会社の切り替えとサインアウト。
struct AccountMenu: ToolbarContent {
    @Environment(AppModel.self) private var app
    let tenant: Tenant

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Section {
                    Text(tenant.name)
                    if let email = app.email { Text(email) }
                }
                Button("会社を切り替える", systemImage: "building.2") { app.switchTenant() }
                Button("サインアウト", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                    Task { await app.signOut() }
                }
            } label: {
                Image(systemName: "person.crop.circle")
                    .accessibilityLabel("アカウント")
            }
        }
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
