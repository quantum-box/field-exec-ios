import Foundation

/// 並べたカードの数字を、見ている人の権限で読む。Web 版の loadExecutiveCards と同じ読み方。
/// 同じ所から読む数字は 1 回にまとめる。見る権限がない所は forbidden にする。
struct ExecutiveCardLoader: Sendable {
    let http: FieldHTTP
    let tenant: TenantHeaders
    var calendar: Calendar = FieldDay.calendar
    var businessDate: Date?
    var siteIds: [String] = []

    enum Source: CaseIterable, Sendable {
        case salesDashboard, orders, arAp, cash, reservations, profit, dailyFlash, storePl
    }

    static func source(of id: ExecutiveCardID) -> Source {
        switch id {
        case .sales, .unpaidInvoices: .salesDashboard
        case .orders, .newCustomers: .orders
        case .receivables, .receivablesOverdue, .payables: .arAp
        case .cashBalance: .cash
        case .reservationsToday: .reservations
        case .grossProfit: .profit
        case .storeSales, .customers, .averageSpend: .dailyFlash
        case .headline, .storeAlerts, .daySales, .budgetRate, .pace, .lastYear, .salesTrend, .storeRanking,
             .laborRate, .foodRate, .liquorRate, .flRate, .storeProfit, .cashFlow: .storePl
        }
    }

    /// `dashboardId` を渡すと、日次PLはそのダッシュボードで選んだお店だけで読む（Web 版と同じ）。
    func load(_ ids: [ExecutiveCardID], now: Date = Date(), dashboardId: String? = nil) async -> ExecutiveCardValues {
        let sources = Set(ids.map(Self.source(of:)))
        let partials = await withTaskGroup(of: ExecutiveCardValues.self) { group in
            for source in sources {
                group.addTask { await self.read(source, ids: ids, now: now, dashboardId: dashboardId) }
            }
            var merged: ExecutiveCardValues = [:]
            for await values in group { merged.merge(values) { _, new in new } }
            return merged
        }
        var result: ExecutiveCardValues = [:]
        for id in ids {
            result[id] = partials[id] ?? .number(Metric(value: nil, error: "数字を読めませんでした"))
        }
        return result
    }

    private func read(_ source: Source, ids: [ExecutiveCardID], now: Date, dashboardId: String?) async -> ExecutiveCardValues {
        switch source {
        case .salesDashboard: await salesDashboard(now)
        case .orders: await orders(now)
        case .arAp: await arAp(now)
        case .cash: await cash(now)
        case .reservations: await reservations(now)
        case .profit: await profit(now)
        case .dailyFlash: await dailyFlash(now)
        case .storePl: await storePl(ids.filter { Self.source(of: $0) == .storePl }, now: now, dashboardId: dashboardId)
        }
    }

    // MARK: - それぞれの読み方

    func get<T: Decodable>(_ type: T.Type, _ path: String, _ query: [(String, String)]) async throws -> T {
        let data = try await http.send(FieldRequest(
            path: path,
            query: query.map { URLQueryItem(name: $0.0, value: $0.1) },
            tenant: tenant
        ))
        return try FieldJSON.decode(type, from: data)
    }

    private func salesDashboard(_ now: Date) async -> ExecutiveCardValues {
        do {
            let response = try await get(
                SalesDashboardResponse.self, "/v1/erp/sales-dashboard",
                [("date_from", ymd(startOfMonth(now))), ("date_to", ymd(now))]
            )
            return [
                .sales: .number(.ok(response.summary.totalSales)),
                .unpaidInvoices: .number(.ok(response.summary.unpaidInvoiceAmount)),
            ]
        } catch {
            return [
                .sales: .number(.failed(error, message: "売上データを取得できませんでした")),
                .unpaidInvoices: .number(.failed(error, message: "請求のデータを取得できませんでした")),
            ]
        }
    }

    private func orders(_ now: Date) async -> ExecutiveCardValues {
        do {
            let response = try await get(
                OrdersResponse.self, "/v1/storekit/orders", [("limit", "1000"), ("offset", "0")]
            )
            let start = startOfMonth(now)
            let end = endOfDay(now)
            let inMonth = response.items.filter { order in
                guard let created = ISODate.parse(order.createdAt) else { return false }
                return created >= start && created <= end
            }
            let customers = Set(inMonth.map { $0.customerId ?? $0.customerEmail ?? $0.userId ?? $0.id })
            return [
                .orders: .number(.ok(Double(inMonth.count))),
                .newCustomers: .number(.ok(Double(customers.count))),
            ]
        } catch {
            return [
                .orders: .number(.failed(error, message: "注文データを取得できませんでした")),
                .newCustomers: .number(.failed(error, message: "顧客データを取得できませんでした")),
            ]
        }
    }

    private func arAp(_ now: Date) async -> ExecutiveCardValues {
        do {
            let summary = try await get(ArApSummary.self, "/v1/erp/ar-ap/summary", [("as_of", ymd(now))])
            return [
                .receivables: .number(.ok(summary.receivableOutstanding)),
                .receivablesOverdue: .number(.ok(summary.receivableOverdue)),
                .payables: .number(.ok(summary.payableOutstanding)),
            ]
        } catch {
            let metric = Metric.failed(error, message: "売掛・買掛のデータを読めませんでした")
            return [.receivables: .number(metric), .receivablesOverdue: .number(metric), .payables: .number(metric)]
        }
    }

    private func cash(_ now: Date) async -> ExecutiveCardValues {
        do {
            let today = ymd(now)
            let response = try await get(
                DailyBalancesResponse.self, "/v1/erp/reconciliation/daily-balances",
                [("from", today), ("to", today)]
            )
            let closing = response.total?.last?.closingBalance
            let metric = response.totalIncomplete == true
                ? Metric(value: closing, error: "残高の分からない口座があります")
                : Metric.ok(closing)
            return [.cashBalance: .number(metric)]
        } catch {
            return [.cashBalance: .number(.failed(error, message: "口座残高を読めませんでした"))]
        }
    }

    private func reservations(_ now: Date) async -> ExecutiveCardValues {
        do {
            let start = calendar.startOfDay(for: now)
            let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
            let response = try await get(
                TotalResponse.self, "/v1/erp/reservations",
                [
                    ("from", ISODate.string(start)), ("limit", "1"), ("offset", "0"),
                    ("status", "confirmed"), ("to", ISODate.string(end)),
                ]
            )
            return [.reservationsToday: .number(.ok(response.total))]
        } catch {
            return [.reservationsToday: .number(.failed(error, message: "予約を読めませんでした"))]
        }
    }

    private func profit(_ now: Date) async -> ExecutiveCardValues {
        do {
            let summary = try await get(
                ProfitSummary.self, "/v1/erp/profit-summary",
                [("group_by", "month"), ("date_from", ymd(startOfMonth(now))), ("date_to", ymd(now))]
            )
            let note = (summary.salesTotal ?? 0) > 0
                ? "粗利率 \(Formatters.percent(summary.grossMarginPct ?? 0))"
                : nil
            return [.grossProfit: .number(.ok(summary.grossProfit), note: note)]
        } catch {
            return [.grossProfit: .number(.failed(error, message: "粗利を読めませんでした"))]
        }
    }

    /// 店舗別の売上・客数・客単価。どれも日次速報の、昨日の行から作る。
    private func dailyFlash(_ now: Date) async -> ExecutiveCardValues {
        let flashTiles: [ExecutiveCardID] = [.customers, .averageSpend]
        do {
            let response = try await get(
                DailyFlashResponse.self, "/v1/erp/master-control/organization/reports/daily-flash",
                [("businessDate", ymd(businessDate ?? yesterday(now)))]
                    + (siteIds.isEmpty ? [] : [("siteIds", siteIds.joined(separator: ","))])
            )
            let rows = response.rows
                .filter { $0.kind == "site" }
                .map { StoreSalesRow(name: $0.label, netSales: $0.mtdNetSales) }
                .sorted { ($0.netSales ?? -1) > ($1.netSales ?? -1) }
            var values: ExecutiveCardValues = [.storeSales: .stores(rows: rows)]
            for id in flashTiles { values[id] = .tile(StoreInsights.flashTile(id, response)) }
            return values
        } catch {
            var values: ExecutiveCardValues = (error as? FieldAPIError) == .forbidden
                ? [.storeSales: .stores(rows: [], forbidden: true)]
                : [.storeSales: .stores(rows: [], error: "店舗別の売上を読めませんでした")]
            for id in flashTiles { values[id] = .tile(nil, problem: CardProblem(error, message: "客数を読めませんでした")) }
            return values
        }
    }

    /// 集計行を含むため、範囲外の行が混ざる応答は部分的にも使わない。
    func readStorePl(_ date: String, dashboardId: String?, dayOnly: Bool = false) async throws -> StoreDailyPl {
        var query = [("businessDate", date)]
        if let dashboardId { query.append(("dashboardId", dashboardId)) }
        if !siteIds.isEmpty { query.append(("siteIds", siteIds.joined(separator: ","))) }
        if dayOnly { query.append(("period", "day")) }
        let report = try await get(StoreDailyPl.self, ReportsModel.path, query)
        guard report.businessDate == date else { throw FieldAPIError.invalidResponse }
        let allowed = Set(siteIds)
        if !allowed.isEmpty, !report.sites.allSatisfy({ $0.siteId.map(allowed.contains) == true }) {
            throw FieldAPIError.invalidResponse
        }
        return report
    }

    /// 結論・予算の達成率・FL比率などは、同じ日次PL（指定日まで）から作るので 1 回だけ読む。
    /// 1日の売上は、先週の同じ曜日とも比べる（読めなくても、その日の売上は出す）。
    private func storePl(_ ids: [ExecutiveCardID], now: Date, dashboardId: String?) async -> ExecutiveCardValues {
        let businessDate = self.businessDate ?? yesterday(now)
        func read(_ date: Date) async throws -> StoreDailyPl {
            try await readStorePl(ymd(date), dashboardId: dashboardId)
        }
        async let weekAgoRead: StoreDailyPl? = ids.contains(.daySales)
            ? try? await read(calendar.date(byAdding: .day, value: -7, to: businessDate) ?? businessDate)
            : nil
        var values: ExecutiveCardValues = [:]
        do {
            let report = try await read(businessDate)
            let weekAgo = await weekAgoRead
            for id in ids {
                switch id.definition.kind {
                case .tile: values[id] = .tile(StoreInsights.tile(id, report: report, weekAgo: weekAgo))
                default: values[id] = .report(report)
                }
            }
        } catch {
            _ = await weekAgoRead
            let problem = CardProblem(error, message: "店舗別の日次PLを読めませんでした")
            for id in ids {
                values[id] = id.definition.kind == .tile ? .tile(nil, problem: problem) : .report(nil, problem: problem)
            }
        }
        return values
    }

    // MARK: - 日付

    /// お店の数字を見る日。Web 版の defaultBusinessDate と同じく昨日。
    func yesterday(_ date: Date) -> Date {
        calendar.date(byAdding: .day, value: -1, to: date) ?? date
    }

    func ymd(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    func startOfMonth(_ date: Date) -> Date {
        calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
    }

    func endOfDay(_ date: Date) -> Date {
        let start = calendar.startOfDay(for: date)
        return (calendar.date(byAdding: .day, value: 1, to: start) ?? start).addingTimeInterval(-0.001)
    }
}

/// API の日時（ISO 8601、小数秒ありとなしの両方）。
enum ISODate {
    static func parse(_ text: String) -> Date? {
        if let date = try? Date(text, strategy: .iso8601) { return date }
        return try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    static func string(_ date: Date) -> String {
        date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }
}
