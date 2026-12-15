import Foundation
import Observation

/// 管理者の設定を読み、この人に出す画面を決める。
@MainActor
@Observable
final class FeaturesModel {
    enum Load: Equatable {
        case loading
        case failed
        case ready([AppFeature])
    }

    private(set) var load: Load = .loading
    /// 共有されたダッシュボード。読めなかったときは nil（ダッシュボードの画面が読み直す）。
    private(set) var dashboards: [ExecutiveDashboard]?

    private let api: FieldAPI
    private let tenant: TenantHeaders
    private let onSessionExpired: @MainActor () -> Void
    private var readAt: Date?

    init(http: FieldHTTP, tenant: TenantHeaders, onSessionExpired: @escaping @MainActor () -> Void) {
        api = FieldAPI(http: http)
        self.tenant = tenant
        self.onSessionExpired = onSessionExpired
    }

    func refresh() async {
        do {
            let features = try await api.listMyFeatures(tenant: tenant)
            if features.contains(.executiveDashboard) {
                dashboards = try? await api.listMyDashboards(tenant: tenant)
            }
            readAt = Date()
            load = .ready(Self.visible(features, dashboards: dashboards))
        } catch FieldAPIError.unauthorized {
            onSessionExpired()
        } catch {
            // 一度読めていたら、前の画面を残す。
            if case .ready = load {} else { load = .failed }
        }
    }

    /// アプリに戻ったとき。管理者が変えた設定を取り込む。
    func refreshIfStale(after interval: TimeInterval = 300) async {
        guard let readAt, Date().timeIntervalSince(readAt) > interval else { return }
        await refresh()
    }

    /// ダッシュボードは共有された人にだけ中身がある。ほかに画面があるなら、空のタブは出さない。
    static func visible(_ features: [AppFeature], dashboards: [ExecutiveDashboard]?) -> [AppFeature] {
        guard dashboards?.isEmpty == true, features.count > 1 else { return features }
        return features.filter { $0 != .executiveDashboard }
    }

    /// タブの名前。ダッシュボードが 1 つだけなら、管理者が付けた名前を出す。
    func title(of feature: AppFeature) -> String {
        if feature == .executiveDashboard, let dashboards, dashboards.count == 1 {
            return dashboards[0].name
        }
        return feature.title
    }
}
