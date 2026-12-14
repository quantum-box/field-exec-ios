import SwiftUI

/// 社長の画面。管理者が並べた数字を、縦 1 列で出す。数字は見る人の権限で読む。
struct DashboardView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: DashboardModel?
    let tenant: Tenant

    var body: some View {
        NavigationStack {
            Group {
                if let model {
                    DashboardContent(model: model)
                } else {
                    ProgressView()
                }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle(model?.selected?.name ?? "社長用ダッシュボード")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { accountMenu }
            }
        }
        .task {
            let model = DashboardModel(
                http: app.http,
                tenant: app.headers(for: tenant),
                onSessionExpired: { [app] in app.sessionExpired() }
            )
            self.model = model
            await model.start()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, let model else { return }
            Task { await model.refreshIfStale() }
        }
    }

    private var accountMenu: some View {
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

private struct DashboardContent: View {
    @Bindable var model: DashboardModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(model.readAt.map { Formatters.readAt($0) } ?? "読み込み中…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)

                if model.dashboards.count > 1, let selected = model.selected {
                    DashboardTabs(
                        dashboards: model.dashboards,
                        selectedId: selected.id,
                        onSelect: { id in Task { await model.select(id) } }
                    )
                }

                switch model.load {
                case .loading:
                    ProgressView("読み込み中…")
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                case .failed:
                    VStack(alignment: .leading, spacing: 12) {
                        Text("ダッシュボードを読めませんでした。電波の良い所でもう一度開いてください。")
                            .foregroundStyle(.red)
                        Button("もう一度読む") { Task { await model.refresh() } }
                            .buttonStyle(.bordered)
                    }
                case .ready:
                    if let selected = model.selected {
                        ExecutiveCardList(cards: selected.cards, values: model.values)
                    } else {
                        Text("あなたに共有されたダッシュボードはまだありません。管理者に「社長用ダッシュボード」を作って共有してもらってください。")
                            .foregroundStyle(.secondary)
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 12))
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .refreshable { await model.refresh() }
    }
}

/// ダッシュボードが 2 つ以上あるときのタブ。横にすべらせて選ぶ。
struct DashboardTabs: View {
    let dashboards: [ExecutiveDashboard]
    let selectedId: String
    let onSelect: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(dashboards) { dashboard in
                    let isSelected = dashboard.id == selectedId
                    Button {
                        onSelect(dashboard.id)
                    } label: {
                        Text(dashboard.name)
                            .font(.subheadline.weight(isSelected ? .semibold : .regular))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                            .background(
                                isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.secondarySystemGroupedBackground)),
                                in: .capsule
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 4)
        }
    }
}
