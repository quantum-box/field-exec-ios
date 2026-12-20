import Foundation
import Observation

/// 送っていない入力を端末に残す。アプリが閉じても、電波が切れても消えない。
struct ReportDraftStore {
    struct Draft: Codable, Equatable {
        var form: ReportForm
        /// 入力を始めたときの日報の版。nil は新規。
        var baseVersion: Int?
    }

    static let prefix = "FieldExec.reportDraft:"
    let defaults: UserDefaults

    func load(_ key: String) -> Draft? {
        defaults.data(forKey: Self.prefix + key).flatMap { try? JSONDecoder().decode(Draft.self, from: $0) }
    }

    func save(_ draft: Draft?, for key: String) {
        if let draft, let data = try? JSONEncoder().encode(draft) {
            defaults.set(data, forKey: Self.prefix + key)
        } else {
            defaults.removeObject(forKey: Self.prefix + key)
        }
    }

    /// 書きかけを全部消す。
    static func clearAll(_ defaults: UserDefaults) {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
            defaults.removeObject(forKey: key)
        }
    }

    /// サインアウトした人の書きかけだけを消す。同じ端末のほかのアカウントの書きかけは残す。
    static func clear(user: String, in defaults: UserDefaults) {
        let mine = prefix + user + ":"
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(mine) {
            defaults.removeObject(forKey: key)
        }
    }
}

struct WorkReportTarget: Identifiable, Sendable, Equatable {
    let siteId: String
    let date: String
    let template: String?
    var id: String { "\(siteId):\(date):\(template ?? "")" }
}

@MainActor
@Observable
final class WorkReportModel {
    enum Load: Equatable {
        case loading
        case forbidden
        case failed
        case noSite
        case ready
    }

    static let path = "/v1/erp/work-reports"

    private(set) var load: Load = .loading
    private(set) var sites: [ReportSite] = []
    private(set) var siteId = ""
    private(set) var businessDate = ""
    private(set) var templateKey = ""
    private(set) var entry: ReportEntry?
    private(set) var saving = false
    /// 入力している間に、ほかの人がこの日報を更新した。どちらを残すかは本人が決める。
    private(set) var conflict = false
    var message: String?
    var failure: String?
    /// 画面の入力。変わるたびに端末へ残す。
    var form = ReportForm() {
        didSet { if form != oldValue, !restoring { keepDraft() } }
    }

    private let client: FeatureClient
    private let drafts: ReportDraftStore
    private let user: String
    private var restoring = false
    /// 画面の入力が、日報のどの版をもとにしているか。
    private var formBase: Int?

    /// user は書きかけを分けるための目印。同じ端末を使う別の人の入力を出さない。
    init(client: FeatureClient, user: String, defaults: UserDefaults = .standard) {
        self.client = client
        self.user = user
        drafts = ReportDraftStore(defaults: defaults)
    }

    var site: ReportSite? { sites.first { $0.id == siteId } }
    var report: WorkReport? { entry?.report?.report }
    var canEdit: Bool { report?.isEditable ?? true }
    var attachments: [ReportAttachment] { report?.content?.attachments ?? [] }
    var issues: [String] {
        entry.map { form.issues($0.template, attachments: attachments.count) } ?? []
    }

    func start(target: WorkReportTarget? = nil) async {
        struct Page: Decodable { let sites: [ReportSite] }
        await reading {
            let page = try await client.get(Page.self, Self.path + "/sites")
            sites = page.sites
            if let target, siteId.isEmpty {
                guard let selected = sites.first(where: { $0.id == target.siteId }),
                      target.date <= selected.currentBusinessDate,
                      target.template == nil || selected.templates.contains(where: { $0.key == target.template })
                else { throw FieldAPIError.forbidden }
                siteId = selected.id
                businessDate = target.date
                templateKey = target.template ?? selected.templates.first?.key ?? ""
            }
            guard let first = site ?? sites.first else {
                load = .noSite
                return
            }
            if siteId.isEmpty {
                siteId = first.id
                businessDate = first.currentBusinessDate
                templateKey = first.templates.first?.key ?? ""
            }
            try await readEntry()
        }
    }

    func selectSite(_ id: String) async {
        guard let next = sites.first(where: { $0.id == id }), id != siteId else { return }
        await select(site: next, date: next.currentBusinessDate, template: next.templates.first?.key ?? "")
    }

    func selectDate(_ date: String) async {
        guard let site, date != businessDate else { return }
        await select(site: site, date: min(date, site.currentBusinessDate), template: templateKey)
    }

    func selectTemplate(_ key: String) async {
        guard let site, key != templateKey else { return }
        await select(site: site, date: businessDate, template: key)
    }

    func save(submit: Bool) async {
        guard !saving, canEdit, let entry else { return }
        message = nil
        failure = nil
        if let first = submit ? issues.first : form.unreadable(entry.template).first {
            failure = first
            return
        }
        saving = true
        defer { saving = false }
        let request = SaveReportRequest(
            siteId: siteId, businessDate: businessDate, templateKey: entry.template.key,
            expectedVersion: report?.version, measures: form.measures(entry.template),
            note: form.note.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            attachments: attachments, proxySourceNote: report?.proxySourceNote, submit: submit
        )
        do {
            _ = try await client.send("POST", Self.path, body: request)
            drafts.save(nil, for: draftKey)
            message = submit ? "日報を提出しました。" : "下書きを保存しました。"
            await reading { try await readEntry() }
        } catch FieldAPIError.unauthorized {
            client.onSessionExpired()
        } catch {
            if error as? FieldAPIError == .http(409) {
                failure = "ほかの人が先にこの日報を更新したので、保存していません。"
                await reading { try await readEntry() }
                return
            }
            failure = switch error as? FieldAPIError {
            case .forbidden: "この日報を出す権限がありません。管理者に確認してください。"
            case .network: "通信できませんでした。入力はこの端末に残っています。電波の良い所でもう一度押してください。"
            default: "保存できませんでした。入力はこの端末に残っています。時間をおいてもう一度押してください。"
            }
        }
    }

    private var draftKey: String {
        [user, client.tenant.operatorId, siteId, businessDate, templateKey].joined(separator: ":")
    }

    private func keepDraft() {
        guard canEdit, entry != nil else { return }
        drafts.save(.init(form: form, baseVersion: formBase), for: draftKey)
    }

    private var savedForm: ReportForm {
        guard let entry, let content = report?.content else { return ReportForm() }
        return ReportForm(template: entry.template, content: content)
    }

    /// 自分の入力をやめて、保存されている内容に替える。
    func useSaved() {
        drafts.save(nil, for: draftKey)
        show(savedForm, base: report?.version, conflict: false)
        failure = nil
    }

    private func show(_ next: ReportForm, base: Int?, conflict: Bool) {
        restoring = true
        defer { restoring = false }
        form = next
        formBase = base
        self.conflict = conflict
    }

    private func select(site: ReportSite, date: String, template: String) async {
        // 保存している間に替えると、別の日の日報として読み直してしまう。
        guard !saving else { return }
        siteId = site.id
        businessDate = date
        templateKey = template
        entry = nil
        message = nil
        failure = nil
        conflict = false
        load = .loading
        await reading { try await readEntry() }
    }

    private func readEntry() async throws {
        let wanted = draftKey
        var query = [("siteId", siteId), ("businessDate", businessDate)]
        if !templateKey.isEmpty { query.append(("templateKey", templateKey)) }
        let next = try await client.get(ReportEntry.self, Self.path + "/entry", query)
        // 読んでいる間に店や日を替えたら、古い結果は捨てる。
        guard wanted == draftKey else { return }
        entry = next
        templateKey = next.template.key
        if canEdit, let draft = drafts.load(draftKey), draft.form != savedForm {
            // 版が違っても入力は消さない。どちらを残すかを画面で聞く。
            show(draft.form, base: draft.baseVersion, conflict: draft.baseVersion != report?.version)
        } else {
            if canEdit { drafts.save(nil, for: draftKey) }
            show(savedForm, base: report?.version, conflict: false)
        }
        load = .ready
    }

    private func reading(_ work: () async throws -> Void) async {
        do {
            try await work()
        } catch FieldAPIError.unauthorized {
            client.onSessionExpired()
        } catch {
            // 一度読めていたら、入力中の画面を残す。
            guard entry == nil else {
                failure = "読み直せませんでした。電波の良い所でもう一度お試しください。"
                return
            }
            load = error as? FieldAPIError == .forbidden ? .forbidden : .failed
        }
    }
}
