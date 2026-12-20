import Foundation
import Observation

@MainActor
@Observable
final class DashboardModel {
    let client: FeatureClient
    let features: FeaturesModel
    var selectedId: String?
    private(set) var snapshot: DashboardSnapshot?
    private(set) var today = FieldDay.ymd(Date())
    private var request = 0

    init(client: FeatureClient, features: FeaturesModel, selectedId: String? = nil) {
        self.client = client
        self.features = features
        self.selectedId = selectedId
    }

    var sources: [ReportSource] {
        ReportSource.list(features.dashboards ?? [], access: features.access)
    }

    var selected: ReportSource? {
        let list = sources
        return list.first { $0.id == selectedId } ?? list.first
    }

    var current: DashboardSnapshot? {
        guard let snapshot, snapshot.dashboard == selected?.dashboard,
              snapshot.businessDate == displayDate else { return nil }
        return snapshot
    }

    var displayDate: String {
        let now = FieldDay.date(ymd: today) ?? Date()
        return FieldDay.ymd((selected?.openOn ?? .today).businessDate(now: now))
    }

    func refresh() async {
        await features.refresh()
        await read()
    }

    /// 長時間のスリープでも日付の更新が分単位で遅れないよう、許容する遅延を指定する。
    func waitForNextDay(now: () -> Date = Date.init) async throws {
        let start = now()
        let midnight = FieldDay.adding(days: 1, to: FieldDay.calendar.startOfDay(for: start))
        try await Task.sleep(for: .seconds(midnight.timeIntervalSince(start)),
                             tolerance: .milliseconds(100), clock: .continuous)
        try Task.checkCancellation()
        let end = now()
        if FieldDay.ymd(end) != today { await read(now: end, force: false) }
    }

    func read(now: Date = Date(), force: Bool = true) async {
        request += 1
        let requested = request
        today = FieldDay.ymd(now)
        guard let dashboard = selected?.dashboard else { snapshot = nil; return }
        if !force, let current, now.timeIntervalSince(current.readAt) < 300 { return }
        let next = await DashboardSnapshot.read(dashboard, day: dashboard.openOn.businessDate(now: now),
                                                http: client.http, tenant: client.tenant, now: now)
        guard !Task.isCancelled, request == requested, dashboard == selected?.dashboard else { return }
        snapshot = next
    }

    /// ファイル用に読み直した数字を、同じ配置・営業日の画面にも使う。履歴の別の日は持ち込まない。
    func reportFile(day: ReportDay, source: ReportSource, files: ReportFiles = .shared) -> ReportFileModel {
        ReportFileModel(client: client, day: day, source: source, files: files) { [weak self] latest in
            guard let self, latest.dashboard == selected?.dashboard,
                  latest.businessDate == displayDate else { return }
            // ファイルを開く前に始めた画面の読み込みで上書きさせない。
            request += 1
            snapshot = latest
        }
    }

    /// 通知は旧レポートの許可があれば従来どおり日次 PL へ、それ以外は共有範囲のまま開く。
    func notificationRoute(date: String) -> ReportRoute? {
        guard let day = FieldDay.date(ymd: date), FieldDay.ymd(day) == date else { return nil }
        let source = features.access.reports ? ReportSource.whole : selected
        return source.map { .file($0, ReportDay(ymd: date, sales: nil)) }
    }
}
