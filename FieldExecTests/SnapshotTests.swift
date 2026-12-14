import SwiftUI
import Testing
@testable import FieldExec

/// 見本の数字で社長の画面を画像にする。目で確かめる用（比べる判定はしない）。
/// 書き出し先は環境変数 TEST_RUNNER_SNAPSHOT_DIR（xcodebuild に渡す）。なければ一時フォルダ。
@MainActor
struct SnapshotTests {
    @Test func 見本の数字で社長の画面を描く() async throws {
        let http = DemoFieldHTTP()
        let dashboards = try await FieldAPI(http: http).listMyDashboards(tenant: DemoFieldHTTP.headers)
        let values = await ExecutiveCardLoader(http: http, tenant: DemoFieldHTTP.headers)
            .load(dashboards[0].cards)
        #expect(values.count == dashboards[0].cards.count)

        for scheme in [ColorScheme.light, .dark] {
            let screen = VStack(alignment: .leading, spacing: 12) {
                Text(dashboards[0].name)
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 12)
                Text(Formatters.readAt(Date()))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                DashboardTabs(dashboards: dashboards, selectedId: dashboards[0].id, onSelect: { _ in })
                ExecutiveCardList(cards: dashboards[0].cards, values: values)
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
            let name = scheme == .dark ? "dashboard-dark.png" : "dashboard-light.png"
            try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
        }
    }
}
