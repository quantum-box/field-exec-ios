import Foundation
import Observation

/// ダッシュボードの画面の状態：共有されたダッシュボード、選んでいるタブ、読んだ数字。
@MainActor
@Observable
final class DashboardModel {
    enum Load: Equatable {
        case loading
        case failed
        case ready([ExecutiveDashboard])
    }

    private(set) var load: Load = .loading
    private(set) var values: ExecutiveCardValues?
    private(set) var readAt: Date?
    var selectedId: String?

    private let api: FieldAPI
    private let loader: ExecutiveCardLoader
    private let tenant: TenantHeaders
    private let onSessionExpired: @MainActor () -> Void
    /// 前に読んだダッシュボードとカード。日次PLはダッシュボードごとにお店が違うので id も見る。
    private var loaded: (id: String, cards: [DashboardCard])?

    init(http: FieldHTTP, tenant: TenantHeaders, onSessionExpired: @escaping @MainActor () -> Void) {
        self.api = FieldAPI(http: http)
        self.loader = ExecutiveCardLoader(http: http, tenant: tenant)
        self.tenant = tenant
        self.onSessionExpired = onSessionExpired
    }

    var dashboards: [ExecutiveDashboard] {
        if case let .ready(dashboards) = load { return dashboards }
        return []
    }

    var selected: ExecutiveDashboard? {
        dashboards.first { $0.id == selectedId } ?? dashboards.first
    }

    /// はじめて開いたとき。
    func start() async {
        guard load == .loading else { return }
        await refresh()
    }

    /// 引っぱって更新・アプリに戻ったとき。ダッシュボードの並びも数字も読み直す。
    func refresh() async {
        do {
            let dashboards = try await api.listMyDashboards(tenant: tenant)
            load = .ready(dashboards)
        } catch FieldAPIError.unauthorized {
            onSessionExpired()
            return
        } catch {
            // 一度読めていたら、前の画面を残す。
            if case .ready = load {} else { load = .failed }
            return
        }
        await loadValues(force: true)
    }

    func select(_ id: String) async {
        selectedId = id
        await loadValues(force: false)
    }

    /// 前に読んでから時間がたっていたら読み直す。
    func refreshIfStale(after interval: TimeInterval = 300) async {
        guard let readAt, Date().timeIntervalSince(readAt) > interval else { return }
        await refresh()
    }

    private func loadValues(force: Bool) async {
        guard let cards = selected?.cards else {
            values = [:]
            readAt = Date()
            return
        }
        let id = selected?.id ?? ""
        if !force, let loaded, loaded.id == id, loaded.cards == cards { return }
        loaded = (id, cards)
        if !force { values = nil }
        let next = await loader.load(cards.compactMap(\.cardID), dashboardId: id)
        // 読んでいる間にタブを替えたら、古い結果は捨てる。
        guard selected?.id == id, selected?.cards == cards else { return }
        values = next
        readAt = Date()
    }
}
