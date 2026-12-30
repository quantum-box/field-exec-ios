import Foundation

/// 書類の見出しと並びを提案する。日報の数値も元ファイルもダッシュボードの設定には入れない。
struct DashboardTemplate: Decodable, Sendable {
    static let path = "/v1/erp/executive-dashboards/draft-from-template"
    private static let limit = 4_000_000

    let name: String
    let cards: [String]
    let tables: [DashboardTable]
    let unsupported: [String]

    enum FileError: Error { case tooLarge, unreadable }

    static func read(_ file: URL, client: FeatureClient) async throws -> Self {
        let data = try await contents(file, limit: limit)
        try Task.checkCancellation()
        let response = try await client.http.send(FieldRequest(
            method: "POST", path: path, tenant: client.tenant, body: data,
            contentType: "application/octet-stream", timeout: 120
        ))
        return try FieldJSON.decode(Self.self, from: response)
    }

    static func contents(_ url: URL, limit: Int) async throws -> Data {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard url.isFileURL, (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              let handle = try? FileHandle(forReadingFrom: url) else { throw FileError.unreadable }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: limit + 1), !data.isEmpty else { throw FileError.unreadable }
        guard data.count <= limit else { throw FileError.tooLarge }
        return data
    }

    /// 読み取り結果をそのまま保存しない。端末でも扱える列・カードに限定し、共有設定を保つ。
    var suggestions: [DashboardCard] {
        let known = Set(DashboardColumn.storeChoices.map(\.key))
        return DashboardCard.layout(cards, tables: tables).filter { card in
            switch card {
            case .card: return true
            case .table(let table):
                return table.id.hasPrefix("table-") && table.columns.allSatisfy { known.contains($0.key) }
            default: return false
            }
        }
    }

    /// 表の見出しに加えて、自動で対応が付かなかった見出しも選べる。値や式は受け取らない。
    var headings: [String] {
        var seen = Set<String>()
        let labels = tables.flatMap { $0.columns.map(\.label) } + unsupported
        return labels.filter { label in
            !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && label.unicodeScalars.count <= 30 &&
                label.rangeOfCharacter(from: .controlCharacters) == nil && seen.insert(label).inserted
        }
    }

    static func choices(for label: String, matching fields: [String: String]) -> [DashboardColumn] {
        DashboardWorkReport.choices.filter { fields[label] == $0.key || !fields.values.contains($0.key) }
    }

    /// 本人が選んだ列だけを見出しの順に並べる。指定のない既存の列（提出状況を含む）は後ろに残す。
    func report(in draft: DashboardDraft, matching fields: [String: String]) -> DashboardWorkReport? {
        guard !fields.isEmpty else { return nil }
        let choices = Set(DashboardWorkReport.choices.map(\.key))
        var used = Set<String>()
        let columns = headings.compactMap { label -> DashboardColumn? in
            guard let key = fields[label], choices.contains(key), used.insert(key).inserted else { return nil }
            return DashboardColumn(key: key, label: label)
        }
        guard !columns.isEmpty else { return nil }
        var report = draft.workReport ?? .standard
        report.columns = columns + report.columns.filter { !used.contains($0.key) }
        return report
    }

    func applying(_ keys: Set<String>, to draft: DashboardDraft,
                  matching fields: [String: String] = [:]) -> DashboardDraft {
        var next = draft
        if next.name == DashboardDraft().name, !name.isEmpty { next.name = name }
        if let report = report(in: draft, matching: fields) {
            next.workReport = report
            if !next.cards.contains("work-report") { next.cards.append("work-report") }
        }
        for item in suggestions where keys.contains(item.key) {
            switch item {
            case .card where !next.cards.contains(item.key): next.cards.append(item.key)
            case .table(var table):
                table.id = DashboardDraft.newTableId()
                next.tables.append(table)
                next.cards.append(table.id)
            default: break
            }
        }
        return next
    }
}
