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
                        AccountMenuButton(tenant: nil)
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
            noTenants
        case let .ready(tenants):
            List(tenants) { tenant in
                Button {
                    app.choose(tenant)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tenant.name).foregroundStyle(.primary)
                            if tenant.isSandbox {
                                Text("検証環境")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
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

    /// このアカウントで入れる会社がない。どのアカウントで見ているかを出し、ほかのアカウントに戻れるようにする。
    private var noTenants: some View {
        ContentUnavailableView {
            Label("入れる会社がありません", systemImage: "building.2")
        } description: {
            if let email = app.email {
                Text("\(email) は、まだどの会社のメンバーにも入っていません。管理者に、会社のメンバーに入れてもらってください。")
            } else {
                Text("管理者に、会社のメンバーに入れてもらってください。")
            }
        } actions: {
            ForEach(app.accounts.filter { $0.id != app.accountId }) { account in
                Button("\(account.email) に切り替える") { app.switchAccount(to: account.id) }
                    .buttonStyle(.borderedProminent)
            }
            Button("もう一度読む") { Task { await load() } }
                .buttonStyle(.bordered)
        }
    }

    private func load() async {
        if case .ready = state {} else { state = .loading }
        do {
            let tenants = try await FieldAPI(http: app.http).listTenants(from: app.tenantListSources)
            state = .ready(tenants)
            app.openPendingTenant(from: tenants)
        } catch FieldAPIError.unauthorized {
            app.sessionExpired()
        } catch {
            state = .failed
        }
    }
}
