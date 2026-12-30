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

    @Test(arguments: [false, true])
    func 最大の文字サイズでもPDFとExcelの名前を一文字ずつ折り返さない(workbook: Bool) throws {
        func draw(width: CGFloat, type: DynamicTypeSize) throws -> CGFloat {
            let name = workbook ? "2026年度営業日報（全店・月次報告用）.xlsx" : nil
            let card = TodayReportActions(today: "2026-12-21", workbookName: name, open: { _ in }, history: {})
                .padding(16)
                .frame(width: width)
                .environment(\.dynamicTypeSize, type)
                .background(Color(.systemGroupedBackground))
            let renderer = ImageRenderer(content: card)
            renderer.scale = 2
            let image = try #require(renderer.uiImage)
            #expect(image.size.width == width)
            let data = try #require(image.pngData())
            let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] ?? NSTemporaryDirectory()
            let file = "\(workbook ? "workbook" : "today")-\(Int(width))-\(type.isAccessibilitySize ? "ax" : "standard").png"
            try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent(file))
            return image.size.height
        }
        let phone = try draw(width: 393, type: .large)
        let large = try draw(width: 393, type: .accessibility5)
        let narrow = try draw(width: 320, type: .accessibility5)
        // 文字を大きくしても、見出し・日付・履歴と二つのボタンを小さい画面内に収める。
        #expect(phone < large && large < (workbook ? 630 : 500))
        #expect(narrow < (workbook ? 680 : 550))
    }

    @Test func 幅の狭い画面では長い見出しとメモを店舗ごとに縦に並べる() throws {
        let daily = DashboardSection(
            title: "閉店日報", when: "2026-03-15",
            columns: ["店舗", "ご来店人数", "引き継ぎ事項", "提出状況", "純売上（円）"],
            rows: [
                .init(cells: [.text("本店"), .amount(72), .text("夕方に来店が集中しました。"), .text("確認済み"), .amount(183500)],
                      target: .init(siteId: "first", date: "2026-03-15", template: nil)),
                .init(cells: [.text("駅前店"), .amount(nil), .text("未入力"), .text("未提出"), .amount(nil)],
                      target: .init(siteId: "second", date: "2026-03-15", template: nil)),
            ]
        )
        func draw(width: CGFloat, type: DynamicTypeSize) throws -> CGFloat {
            let card = DashboardTableCard(section: daily, onReport: { _ in })
                .padding(16)
                .frame(width: width)
                .environment(\.dynamicTypeSize, type)
                .background(Color(.systemGroupedBackground))
            let renderer = ImageRenderer(content: card)
            renderer.scale = 2
            let image = try #require(renderer.uiImage)
            #expect(image.size.width == width)
            let data = try #require(image.pngData())
            let dir = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] ?? NSTemporaryDirectory()
            try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("work-report-\(Int(width)).png"))
            return image.size.height
        }
        let compact = try draw(width: 320, type: .accessibility1)
        let phone = try draw(width: 393, type: .large)
        let wide = try draw(width: 900, type: .large)
        #expect(compact > phone && phone > wide)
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
