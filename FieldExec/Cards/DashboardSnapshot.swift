import Foundation

/// 画面と PDF・Excel が共有する、あるダッシュボードの 1 営業日の数字。
struct DashboardSnapshot: Sendable {
    let dashboard: ExecutiveDashboard
    let businessDate: String
    let values: ExecutiveCardValues
    let tables: [String: DashboardSection]
    let readAt: Date

    /// 通信に失敗したカードを空欄のまま提出できる書類にしない。閲覧対象外のカードは理由だけを残す。
    func checkForExport() throws {
        var readable = false
        for card in dashboard.cards {
            let problem: CardProblem?
            if let id = card.cardID {
                guard let value = values[id] else { throw FieldAPIError.invalidResponse }
                switch value {
                case .number(let metric, _):
                    problem = metric.forbidden ? .forbidden : metric.error.map(CardProblem.failed)
                case .stores(_, let error, let forbidden):
                    problem = forbidden ? .forbidden : error.map(CardProblem.failed)
                case .tile(_, let issue), .report(_, let issue): problem = issue
                }
            } else if let table = tables[card.key] {
                problem = table.problem
            } else {
                continue
            }
            switch problem {
            case nil: readable = true
            case .forbidden: continue
            case .failed: throw FieldAPIError.network
            }
        }
        guard readable else { throw FieldAPIError.forbidden }
    }

    /// 店舗の数字だけ日付を指定できる。会社全体のカードは今月・現在の値なので対象期間を明記する。
    static func read(_ dashboard: ExecutiveDashboard, day: Date, http: FieldHTTP, tenant: TenantHeaders,
                     now: Date = Date()) async -> Self {
        let reader = ExecutiveCardLoader(http: http, tenant: tenant, businessDate: day, siteIds: dashboard.siteIds)
        return await reader.snapshot(dashboard, day: day, now: now)
    }
}

extension ExecutiveCardLoader {
    fileprivate func snapshot(_ dashboard: ExecutiveDashboard, day: Date, now: Date) async -> DashboardSnapshot {
        let date = FieldDay.ymd(day)
        let tables = dashboard.cards.compactMap { card -> DashboardTable? in
            if case .table(let table) = card { return table }
            return nil
        }
        var ids = dashboard.cards.compactMap(\.cardID)
        // 累計の表は結論やランキングと元データが同じなので、1 回だけ読む。
        let cumulative = tables.contains { $0.period != "day" }
        let reportID = ids.first { Self.source(of: $0) == .storePl && $0.definition.kind != .tile } ?? .headline
        if cumulative && !ids.contains(reportID) { ids.append(reportID) }
        let requested = ids
        async let values = load(requested, now: now, dashboardId: dashboard.id)
        async let daily = dayTable(tables, dashboardId: dashboard.id, date: date)
        async let work = workReport(dashboard, day: day)
        async let ledgers = reportSections(dashboard.cards.compactMap { card -> DashboardReport? in
            if case .report(let report) = card { return report }
            return nil
        }, date: date)
        let (cards, dayResult, report, reportTables) = await (values, daily, work, ledgers)
        var sections = reportTables
        if let report { sections["work-report"] = report }
        for table in tables {
            let isDay = table.period == "day"
            let timing = isDay ? date : "月初から\(date)まで"
            let value = isDay ? dayResult : cards[reportID]
            if case let .report(data?, _) = value {
                sections[table.id] = table.section(report: data, when: timing)
            } else if case let .report(_, problem) = value {
                sections[table.id] = .init(title: table.title, when: timing,
                                           lines: [problem?.message ?? "店舗の数字を読めませんでした。"],
                                           problem: problem ?? .failed("店舗の数字を読めませんでした。"))
            }
        }
        return DashboardSnapshot(dashboard: dashboard, businessDate: date, values: cards,
                                 tables: sections, readAt: Date())
    }

    private func dayTable(_ tables: [DashboardTable], dashboardId: String, date: String) async -> ExecutiveCardValue? {
        guard tables.contains(where: { $0.period == "day" }) else { return nil }
        do {
            let report = try await readStorePl(date, dashboardId: dashboardId, dayOnly: true)
            return .report(report)
        } catch {
            return .report(nil, problem: CardProblem(error, message: "店舗の数字を読めませんでした。"))
        }
    }

    private func workReport(_ dashboard: ExecutiveDashboard, day: Date) async -> DashboardSection? {
        guard let card = dashboard.cards.first(where: { $0.key == "work-report" }),
              case let .workReport(layout) = card else { return nil }
        let date = FieldDay.ymd(day)
        var section = DashboardSection(title: layout.title, when: date)
        do {
            // 日報の終了日は範囲に含まない。複数店の共有では、応答から対象の店だけを採用する。
            var query = [("from", date), ("to", FieldDay.ymd(FieldDay.adding(days: 1, to: day)))]
            if let site = siteIds.first, siteIds.count == 1 { query.append(("siteId", site)) }
            let keys = Set(layout.columns.map(\.key))
            if !keys.isDisjoint(with: ["grossSales", "discount", "refund", "transactionCount", "groupCount"]) {
                query.append(("includeMeasures", "true"))
            }
            if keys.contains("note") { query.append(("includeNote", "true")) }
            let result = try await get(DashboardOverview.self, "/v1/erp/work-reports/overview", query)
            let included = Set(siteIds)
            let rows = result.days.filter {
                $0.businessDate == date && (included.isEmpty || included.contains($0.siteId))
            }
            guard !rows.isEmpty else {
                section.lines = ["対象の店舗がありません。"]
                return section
            }
            section.lines = ["速報です。確認済みの報告がない場合は、直近の提出内容を表示します。"]
            section.columns = ["店舗"] + layout.columns.map(\.label)
            section.rows = rows.map { row in
                .init(cells: [.text(row.siteName.nilIfEmpty ?? "名称未設定")] + layout.columns.map { row.cell($0.key) },
                      target: .init(siteId: row.siteId, date: date, template: row.report?.templateKey))
            }
        } catch FieldAPIError.forbidden {
            section.problem = .forbidden
            section.lines = ["日報を見る権限がありません。"]
        } catch {
            let message = "日報を読めませんでした。もう一度読み込んでください。"
            section.problem = .failed(message)
            section.lines = [message]
        }
        return section
    }
}

/// 日報の正本から、表示と出力に使う項目だけを読む。
private struct DashboardOverview: Decodable {
    struct Report: Decodable {
        let templateKey: String?
        let netSalesMinor: Int?
        let customerCount: Int?
        let grossSalesMinor: Int?
        let discountMinor: Int?
        let refundMinor: Int?
        let transactionCount: Int?
        let groupCount: Int?
        let note: String?
        let adoptionStatus: String?
        let proxy: Bool?
    }

    struct Day: Decodable {
        let siteId: String
        let siteName: String
        let businessDate: String
        let indicator: String
        let needsRecheck: Bool?
        let report: Report?

        func cell(_ key: String) -> DashboardCell {
            switch key {
            case "status":
                let label = statuses[indicator] ?? "未確認"
                return .text([label, needsRecheck == true ? "再確認" : nil, report?.proxy == true ? "代理入力" : nil]
                    .compactMap { $0 }.joined(separator: "・"))
            case "netSales": return .amount(report?.netSalesMinor)
            case "customerCount": return .amount(report?.customerCount)
            case "grossSales": return .amount(report?.grossSalesMinor)
            case "discount": return .amount(report?.discountMinor)
            case "refund": return .amount(report?.refundMinor)
            case "transactionCount": return .amount(report?.transactionCount)
            case "groupCount": return .amount(report?.groupCount)
            case "note": return .text(report?.note?.nilIfEmpty ?? "未入力")
            case "adoption":
                guard let status = report?.adoptionStatus else { return .text("—") }
                return .text(adoptions[status] ?? "未確認")
            default: return .text("未対応")
            }
        }
    }

    private static let statuses = [
        "closed_day": "休業", "confirmed": "確認済み", "confirmed_zero": "確認済み（0円）",
        "correcting": "訂正中", "drafting": "入力中（未提出）", "not_operating": "営業期間外",
        "not_submitted": "未提出", "returned": "差戻し", "submitted": "確認待ち", "upcoming": "予定",
    ]
    private static let adoptions = [
        "adopted": "採用済み", "failed": "採用に失敗", "not_attempted": "未採用", "skipped_by_policy": "採用対象外",
    ]
    let days: [Day]
}
