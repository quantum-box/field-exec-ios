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

    private(set) var access = DashboardAccess()
    private(set) var managedDashboards: [DashboardSummary]?
    var canManageDashboards: Bool { access.cards && managedDashboards != nil }
    private var revision = 0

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
        revision += 1
        let requested = revision
        do {
            let features = try await api.listMyFeatures(tenant: tenant)
            let access = DashboardAccess(cards: features.contains(.executiveDashboard),
                                         reports: features.contains(.reports),
                                         submitReports: features.contains(.workReports))
            var shared: [ExecutiveDashboard]?
            if access.cards || access.reports {
                do { shared = try await api.listMyDashboards(tenant: tenant) }
                catch FieldAPIError.unauthorized { throw FieldAPIError.unauthorized }
                catch { shared = nil }
            }
            guard requested == revision else { return }
            self.access = access
            dashboards = shared
            readAt = Date()
            load = .ready(Self.visible(features, dashboards: canManageDashboards ? nil : shared))
            // 管理画面を読める人は、1 枚も作っていないときから作成を始められる。
            let managed: [DashboardSummary]?
            do { managed = access.cards ? try await api.listManagedDashboards(tenant: tenant) : nil }
            catch FieldAPIError.unauthorized { throw FieldAPIError.unauthorized }
            catch { managed = nil }
            guard requested == revision else { return }
            managedDashboards = managed
            load = .ready(Self.visible(features, dashboards: canManageDashboards ? nil : shared))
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
        // 機能ごとの許可は維持し、最初に出てきた場所にタブを 1 つだけ置く。
        var merged: [AppFeature] = []
        for feature in features {
            if feature == .reports || feature == .executiveDashboard {
                if !merged.contains(.executiveDashboard) { merged.append(.executiveDashboard) }
            } else {
                merged.append(feature)
            }
        }
        if dashboards?.isEmpty == true && !features.contains(.reports) && merged.count > 1 {
            merged.removeAll { $0 == .executiveDashboard }
        }
        return merged
    }

    /// タブの名前。ダッシュボードが 1 つだけなら、管理者が付けた名前を出す。
    func title(of feature: AppFeature) -> String {
        if feature == .executiveDashboard, !access.reports, let dashboards, dashboards.count == 1 {
            return dashboards[0].name
        }
        return feature.title
    }
}
