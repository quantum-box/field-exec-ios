import SwiftUI

/// 見る会社（テナント）を選ぶ画面。
struct TenantPickerView: View {
    @Environment(AppModel.self) private var app
    @State private var state: LoadState = .loading

    enum LoadState {
        case loading
        case failed
        case ready([Tenant])
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("会社を選ぶ")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("サインアウト") { Task { await app.signOut() } }
                    }
                }
        }
        .task { await load() }
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case .loading:
            ProgressView("読み込み中…")
        case .failed:
            ContentUnavailableView {
                Label("会社の一覧を読めませんでした", systemImage: "wifi.exclamationmark")
            } description: {
                Text("電波の良い所でもう一度お試しください。")
            } actions: {
                Button("もう一度読む") { Task { await load() } }
                    .buttonStyle(.bordered)
            }
        case let .ready(tenants) where tenants.isEmpty:
            ContentUnavailableView(
                "入れる会社がありません",
                systemImage: "building.2",
                description: Text("管理者に、この会社のメンバーに入れてもらってください。")
            )
        case let .ready(tenants):
            List(tenants) { tenant in
                Button {
                    app.choose(tenant)
                } label: {
                    HStack {
                        Text(tenant.name).foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .refreshable { await load() }
        }
    }

    private func load() async {
        if case .ready = state {} else { state = .loading }
        do {
            let tenants = try await FieldAPI(http: app.http).listTenants(listHeaders: app.listHeaders)
            state = .ready(tenants)
        } catch FieldAPIError.unauthorized {
            app.sessionExpired()
        } catch {
            state = .failed
        }
    }
}
