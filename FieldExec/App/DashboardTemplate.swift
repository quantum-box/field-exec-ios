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
        let data = try await contents(file)
        try Task.checkCancellation()
        let response = try await client.http.send(FieldRequest(
            method: "POST", path: path, tenant: client.tenant, body: data,
            contentType: "application/octet-stream", timeout: 120
        ))
        return try FieldJSON.decode(Self.self, from: response)
    }

    private static func contents(_ url: URL) async throws -> Data {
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

    func applying(_ keys: Set<String>, to draft: DashboardDraft) -> DashboardDraft {
        var next = draft
        if next.name == DashboardDraft().name, !name.isEmpty { next.name = name }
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
