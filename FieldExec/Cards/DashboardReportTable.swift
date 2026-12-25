import Foundation

/// Web の「集計表」。台帳と行・列・期間を設定するだけの表で、表が増えてもアプリの画面やカードは増やさない。
/// 設定を読むのはサーバーなので、アプリは中身を解釈せず、受け取ったまま送り返す。
struct DashboardReport: Sendable, Hashable, Identifiable {
    static let path = "/v1/erp/dashboard-reports/"

    var id: String
    var title: String
    var source: String
    var definition: JSONValue

    init?(_ definition: JSONValue) {
        guard case let .object(fields) = definition,
              case let .string(id)? = fields["id"],
              case let .string(title)? = fields["title"],
              case let .string(source)? = fields["source"],
              !source.isEmpty, source.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        self.id = id
        self.title = title
        self.source = source
        self.definition = definition
    }

    /// ダッシュボードの一覧から、配置ごとの集計表の設定を読む。
    /// 項目名を変えずに送り返すので、キーを読み替える `FieldJSON` は使わない。
    static func byDashboard(_ data: Data) -> [String: [DashboardReport]] {
        struct Raw: Decodable {
            struct Dashboard: Decodable {
                let id: String
                let reports: [JSONValue]?
            }
            let dashboards: [Dashboard]
        }
        let raw = try? JSONDecoder().decode(Raw.self, from: data)
        return Dictionary((raw?.dashboards ?? []).map { ($0.id, ($0.reports ?? []).compactMap(DashboardReport.init)) },
                          uniquingKeysWith: { first, _ in first })
    }
}

enum JSONValue: Codable, Sendable, Hashable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let box = try decoder.singleValueContainer()
        if box.decodeNil() {
            self = .null
        } else if let value = try? box.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? box.decode(Int.self) {
            self = .int(value)
        } else if let value = try? box.decode(Double.self) {
            self = .double(value)
        } else if let value = try? box.decode(String.self) {
            self = .string(value)
        } else if let value = try? box.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try box.decode([String: JSONValue].self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.singleValueContainer()
        switch self {
        case .null: try box.encodeNil()
        case let .bool(value): try box.encode(value)
        case let .int(value): try box.encode(value)
        case let .double(value): try box.encode(value)
        case let .string(value): try box.encode(value)
        case let .array(value): try box.encode(value)
        case let .object(value): try box.encode(value)
        }
    }
}

struct DashboardReportRequest: Encodable {
    let businessDate: String
    let siteIds: [String]?
    let report: JSONValue
}

/// サーバーが集計した表。どの台帳でも同じ形なので、この 1 つで表・PDF・Excel に出す。
struct DashboardReportResult: Decodable {
    struct Heading: Decodable {
        let label: String
    }

    struct Cell: Decodable {
        let kind: String
        let text: String?
        let value: Int?
        let signed: Bool?
        let bp: Int?

        /// 空の値は Web 版と同じく、入力する行の金額は「未入力」、差・率・合計は「—」。
        func cell(inRow: Bool) -> DashboardCell {
            let none = DashboardCell.text("—")
            switch kind {
            case "text": return .text(text ?? "")
            case "amount":
                if let value { return .amount(value, signed: signed ?? false) }
                return inRow && signed != true ? .amount(nil) : none
            case "rate": return bp.map { .rate($0) } ?? none
            case "points": return bp.map { .points($0) } ?? none
            default: return .text("未対応")
            }
        }
    }

    struct Row: Decodable {
        let kind: String
        let cells: [Cell]
    }

    let title: String
    let when: String
    let columns: [Heading]
    let rows: [Row]
    let hiddenRows: Int?
    let notes: [String]?

    func section() throws -> DashboardSection {
        var section = DashboardSection(title: title, when: when)
        var lines = notes ?? []
        if let hiddenRows, hiddenRows > 0 {
            lines.insert("ほか \(hiddenRows) 行あります。合計には入っています。", at: 0)
        }
        if rows.isEmpty { lines.insert("この期間の記録がありません。", at: 0) }
        // PDF・Excel に書き出せる説明は 20 行まで。
        section.lines = Array(lines.prefix(20))
        guard !rows.isEmpty else { return section }
        section.columns = columns.map(\.label)
        section.rows = try rows.map { row in
            guard row.cells.count == columns.count else { throw FieldAPIError.invalidResponse }
            let inRow = row.kind == "row"
            return DashboardRow(cells: row.cells.map { $0.cell(inRow: inRow) }, emphasis: !inRow)
        }
        return section
    }
}

extension ExecutiveCardLoader {
    /// ダッシュボードの集計表を、見ている人の権限でまとめて読む。
    func reportSections(_ reports: [DashboardReport], date: String) async -> [String: DashboardSection] {
        await withTaskGroup(of: (String, DashboardSection).self) { group in
            for report in reports {
                group.addTask { (report.id, await self.reportSection(report, date: date)) }
            }
            var sections: [String: DashboardSection] = [:]
            for await (id, section) in group { sections[id] = section }
            return sections
        }
    }

    private func reportSection(_ report: DashboardReport, date: String) async -> DashboardSection {
        var section = DashboardSection(title: report.title, when: date)
        do {
            let body = DashboardReportRequest(businessDate: date, siteIds: siteIds.isEmpty ? nil : siteIds,
                                              report: report.definition)
            let data = try await http.send(FieldRequest(
                method: "POST", path: DashboardReport.path + report.source, tenant: tenant,
                body: JSONEncoder().encode(body), timeout: 60
            ))
            return try FieldJSON.decode(DashboardReportResult.self, from: data).section()
        } catch FieldAPIError.forbidden {
            // 権限が無いときと、会社で集計表を開けていないときの両方が 403。
            section.problem = .forbidden
            section.lines = ["この表を見る権限がないか、まだアプリに出していません。"]
        } catch {
            let message = "表を読めませんでした。もう一度読み込んでください。"
            section.problem = .failed(message)
            section.lines = [message]
        }
        return section
    }
}
