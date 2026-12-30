import Foundation
import Observation

enum DashboardEditorTarget: Identifiable, Hashable {
    case new
    case edit(String)
    case duplicate(String)

    var id: Self { self }

    var title: String {
        switch self {
        case .new: "ダッシュボードを作る"
        case .edit: "ダッシュボードを編集"
        case .duplicate: "ダッシュボードを複製"
        }
    }
}

/// 管理画面からのみ読む。閲覧用 API は他の閲覧者を伏せるため、更新の土台にしない。
struct DashboardDraft: Codable, Equatable, Sendable {
    var id: String?
    var name = "営業日報"
    var cards = ["work-report"]
    var tables: [DashboardTable] = []
    var viewerUserIds: [String] = []
    var siteIds: [String] = []
    var openOn = "today"
    var reportDates = "daily"
    var workReport: DashboardWorkReport? = .standard
    var workbook: DashboardWorkbook?

    var layout: [DashboardCard] {
        DashboardCard.layout(cards, tables: tables, workReport: workReport ?? .standard)
    }

    var problem: String? {
        func valid(_ text: String, max: Int) -> Bool {
            !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.unicodeScalars.count <= max &&
                text.rangeOfCharacter(from: .controlCharacters) == nil
        }
        func checkTable(_ title: String, _ columns: [DashboardColumn]) -> String? {
            if !valid(title, max: 40) { return "表の名前を1〜40文字で入力してください。" }
            if columns.isEmpty || columns.count > 30 { return "表の列を1〜30個選んでください。" }
            if columns.contains(where: { !valid($0.label, max: 30) }) {
                return "列の見出しを1〜30文字で入力してください。"
            }
            return nil
        }
        if !valid(name, max: 40) { return "ダッシュボードの名前を1〜40文字で入力してください。" }
        if cards.isEmpty || cards.count > 12 { return "カードを1〜12枚選んでください。" }
        if viewerUserIds.count > 50 { return "見る人は50人までです。" }
        if siteIds.count > 200 { return "店舗は200店までです。" }
        if tables.count > 6 { return "店舗別の表は6枚までです。" }
        if cards.contains("work-report"), let report = workReport {
            if let error = checkTable(report.title, report.columns) { return error }
            if !report.columns.contains(where: { $0.key == "status" }) { return "日報には提出状況が必要です。" }
        }
        for table in tables {
            if let error = checkTable(table.title, table.columns) { return error }
            if table.period == "day" && table.columns.contains(where: \.monthly) {
                return "「\(table.title)」から月単位の列を外すか、期間を「月初から」にしてください。"
            }
        }
        return nil
    }

    /// 店舗の絞り込みは保ち、共有相手を引き継がない新規の下書きにする。
    func duplicate() -> Self {
        var copy = self
        copy.id = nil
        copy.viewerUserIds = []
        copy.workbook = nil
        let suffix = "（コピー）"
        while copy.name.unicodeScalars.count + suffix.unicodeScalars.count > 40 {
            copy.name.removeLast()
        }
        copy.name += suffix
        return copy
    }

    mutating func remove(_ index: Int) {
        let id = cards.remove(at: index)
        tables.removeAll { $0.id == id }
        if id == "work-report" { workReport = nil }
    }

    static func newTableId() -> String {
        "table-" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    mutating func addTable() {
        let id = Self.newTableId()
        tables.append(.init(id: id, title: "店舗別の売上",
                            columns: [.init(key: "dayBudget", label: "当日予算"), .init(key: "daySales", label: "当日売上")],
                            period: "day"))
        cards.append(id)
    }
}

extension DashboardColumn {
    var monthly: Bool {
        ["pace", "monthBudget", "budgetAchievement", "profitTarget", "profit", "profitAchievement",
         "profitRate", "lastYearMonthSales", "lastYearMonthDiff"].contains(key)
    }

    static var storeChoices: [Self] {
        var seen = Set<String>()
        return DashboardTable.presets.dropFirst().flatMap(\.columns).filter { seen.insert($0.key).inserted }
    }
}

@MainActor
@Observable
final class DashboardEditor {
    struct Member: Decodable, Identifiable {
        let id: String
        let name: String?
        let email: String?
        var label: String { name?.nilIfEmpty ?? email?.nilIfEmpty ?? "名前未設定" }
    }
    struct Site: Decodable, Identifiable {
        let id: String
        let name: String
    }
    private struct List: Decodable {
        let dashboards: [DashboardDraft]
        let workbookEnabled: Bool?

        func record(_ id: String) throws -> DashboardDraft {
            guard var record = dashboards.first(where: { $0.id == id }) else { throw FieldAPIError.http(404) }
            if workbookEnabled != true { record.workbook = nil }
            return record
        }
    }
    private struct Members: Decodable { let users: [Member] }
    private struct Sites: Decodable { let sites: [Site] }

    let target: DashboardEditorTarget
    let client: FeatureClient
    let email: String?
    var draft = DashboardDraft()
    private(set) var original: DashboardDraft?
    private(set) var workbookEnabled = false
    private(set) var workbook: WorkbookDraft?

    var problem: String? { draft.problem ?? workbook?.problem(siteIds: draft.siteIds) }

    func applyWorkbook(_ next: WorkbookDraft?) {
        guard workbookEnabled else { return }
        if let next, case .upload = next.source {
            let addingCard = !draft.cards.contains("work-report")
            if addingCard {
                draft.cards.append("work-report")
                draft.workReport = .standard
            }
            if addingCard || (workbook == nil && original?.workbook == nil) {
                draft.openOn = "today"
            }
        }
        workbook = next
        failure = nil
    }

    func removeCard(_ index: Int) {
        if draft.cards[index] == "work-report" { workbook = nil }
        draft.remove(index)
    }
    private(set) var members: [Member] = []
    private(set) var sites: [Site]?
    private(set) var loaded = false
    private(set) var saving = false
    private(set) var failure: String?

    init(target: DashboardEditorTarget, client: FeatureClient, email: String?) {
        self.target = target
        self.client = client
        self.email = email
    }

    private func saved() async throws -> List {
        try await client.get(List.self, FieldAPI.adminDashboardsPath)
    }

    func load() async {
        failure = nil
        do {
            let admin = try await saved()
            workbookEnabled = admin.workbookEnabled == true && !(client.http is DemoFieldHTTP)
            switch target {
            case .new: break
            case .duplicate(let id): draft = try admin.record(id).duplicate()
            case .edit(let id):
                draft = try admin.record(id)
                original = draft
                workbook = draft.workbook.map(WorkbookDraft.init(saved:))
            }
            let list = try await client.get(Members.self, "/v1/field/iam/users")
            members = list.users.sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
            if original == nil, let email, !email.isEmpty {
                let matches = members.filter { $0.email?.lowercased() == email.lowercased() }
                if matches.count == 1, let me = matches.first { draft.viewerUserIds = [me.id] }
            }
            sites = try? await client.get(Sites.self, WorkReportModel.path + "/sites").sites
            loaded = true
        } catch FieldAPIError.unauthorized {
            client.onSessionExpired()
        } catch {
            failure = "設定を読み込めませんでした。管理者の権限と通信状態を確認してください。"
        }
    }

    func save() async -> String? {
        guard loaded, !saving, problem == nil else { return nil }
        saving = true
        failure = nil
        defer { saving = false }
        do {
            let method: String
            let path: String
            switch target {
            case .new, .duplicate:
                method = "POST"
                path = FieldAPI.adminDashboardsPath
            case .edit(let id):
                guard try await saved().record(id) == original else {
                    failure = "ほかの人が設定を更新しました。編集画面を開き直してください。"
                    return nil
                }
                method = "PUT"
                path = FieldAPI.adminDashboardsPath + "/" + id
            }
            let input = DashboardSave(draft: draft, workbook: workbook)
            let data = try await client.send(method, path, body: input,
                                             showsValidationErrors: workbook != nil || draft.workbook != nil)
            struct Saved: Decodable { let id: String }
            return try FieldJSON.decode(Saved.self, from: data).id
        } catch FieldAPIError.unauthorized {
            client.onSessionExpired()
        } catch let error as FieldValidationError {
            failure = error.message
        } catch FieldAPIError.forbidden {
            failure = workbook != nil || draft.workbook != nil
                ? "ダッシュボードを管理する権限またはひな形の利用設定を確認してください。"
                : "ダッシュボードを管理する権限がありません。"
        } catch {
            failure = "保存できませんでした。設定と通信状態を確認してください。"
        }
        return nil
    }
}
