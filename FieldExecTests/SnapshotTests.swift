import SwiftUI
import Testing
@testable import FieldExec

/// 見本の数字で社長の画面を画像にする。目で確かめる用（比べる判定はしない）。
/// 書き出し先は環境変数 TEST_RUNNER_SNAPSHOT_DIR（xcodebuild に渡す）。なければ一時フォルダ。
@MainActor
struct SnapshotTests {
    @Test(arguments: [0, 1]) func 見本の数字で社長の画面を描く(index: Int) async throws {
        let http = DemoFieldHTTP()
        let dashboards = try await FieldAPI(http: http).listMyDashboards(tenant: DemoFieldHTTP.headers)
        let dashboard = dashboards[index]
        let snapshot = await DashboardSnapshot.read(dashboard, day: dashboard.openOn.businessDate(now: Date()),
                                                    http: http, tenant: DemoFieldHTTP.headers)
        let sources = ReportSource.list(dashboards, access: DashboardAccess(cards: true, reports: true))
        #expect(dashboard.cards.compactMap(\.cardID).allSatisfy { snapshot.values[$0] != nil })

        for scheme in [ColorScheme.light, .dark] {
            let screen = VStack(alignment: .leading, spacing: 12) {
                Text(dashboard.name)
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 12)
                Text(Formatters.readAt(Date()))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                DashboardTabs(sources: sources, selectedId: dashboard.id, onSelect: { _ in })
                TodayReportActions(today: FieldDay.ymd(Date()), open: { _ in }, history: {})
                ExecutiveCardList(cards: dashboard.cards, values: snapshot.values, snapshot: snapshot)
            }
            .padding(16)
            .frame(width: 393)
            .background(Color(.systemGroupedBackground))
            .environment(\.colorScheme, scheme)

            let renderer = ImageRenderer(content: screen)
            renderer.scale = 3
            let image = try #require(renderer.uiImage)
            let data = try #require(image.pngData())
            let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] ?? NSTemporaryDirectory()
            let name = (index == 0 ? "dashboard" : "store-dashboard") + (scheme == .dark ? "-dark.png" : "-light.png")
            try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
        }
    }

    @Test func 見本の数字で店舗別の日次PLの表を描く() async throws {
        let http = DemoFieldHTTP()
        let data = try await http.send(FieldRequest(
            path: ReportsModel.path, query: [URLQueryItem(name: "businessDate", value: "2026-03-15")],
            tenant: DemoFieldHTTP.headers
        ))
        let report = try FieldJSON.decode(StoreDailyPl.self, from: data)
        let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] ?? NSTemporaryDirectory()
        for (block, scheme) in [(PlBlock.sales, ColorScheme.light), (.fl, .light), (.profit, .dark)] {
            // List は ImageRenderer では描けないので、画面に置いて写す。
            let view = NavigationStack {
                StoreDailyPlTable(report: report, block: .constant(block))
                    .navigationTitle("3月15日（日）")
                    .navigationBarTitleDisplayMode(.inline)
            }
            .environment(\.colorScheme, scheme)
            let host = UIHostingController(rootView: view)
            host.overrideUserInterfaceStyle = scheme == .dark ? .dark : .light
            let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
            let window = UIWindow(windowScene: scene)
            window.frame = CGRect(x: 0, y: 0, width: 393, height: 1400)
            window.rootViewController = host
            window.makeKeyAndVisible()
            try await Task.sleep(for: .seconds(1))
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let data = try #require(image.pngData())
            try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("store-daily-pl-\(block.rawValue).png"))
            window.isHidden = true
        }
    }
}
