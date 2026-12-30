import Foundation

struct DashboardWorkbook: Codable, Hashable, Sendable {
    static let path = FieldAPI.adminDashboardsPath + "/workbooks"
    static let limit = 1_048_576

    struct Reference: Decodable, Hashable, Sendable {
        let name: String
        let revision: String
    }

    struct Sheet: Codable, Hashable, Sendable {
        let name: String
        let formulaCount: Int
    }

    enum Field: String, Codable, CaseIterable, Sendable {
        case businessDate, siteName, grossSales, discount, refund, netSales
        case customerCount, groupCount, transactionCount, status, adoption, note

        var label: String {
            switch self {
            case .businessDate: "営業日"
            case .siteName: "店舗名"
            default: DashboardWorkReport.choices.first { $0.key == rawValue }?.label ?? "日報の項目"
            }
        }
    }

    struct Binding: Codable, Hashable, Sendable {
        var sheet: String
        var cell: String
        var key: Field
        var siteId: String?

        var address: String {
            let value = cell.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.allSatisfy(\.isASCII) ? value.uppercased() : value
        }

        var validAddress: Bool {
            let letters = address.prefix { $0.isASCII && $0.isLetter }
            let digits = address.dropFirst(letters.count)
            guard (1...3).contains(letters.count), letters.count < 3 || letters <= "XFD",
                  digits.first != "0", digits.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let row = Int(digits) else { return false }
            return (1...1_048_576).contains(row)
        }
    }

    let name: String
    let revision: String
    let sheets: [Sheet]
    let bindings: [Binding]
    let warnings: [String]
}

struct WorkbookDraft: Sendable {
    struct Row: Identifiable, Sendable {
        let id = UUID()
        var binding: DashboardWorkbook.Binding
    }

    enum Source: Sendable {
        case saved
        case upload(Data)
    }

    let name: String
    let source: Source
    let sheets: [DashboardWorkbook.Sheet]
    let warnings: [String]
    var rows: [Row]

    init(saved: DashboardWorkbook) {
        name = saved.name
        source = .saved
        sheets = saved.sheets
        warnings = saved.warnings
        rows = saved.bindings.map(Row.init(binding:))
    }

    private struct Inspection: Decodable {
        let sheets: [DashboardWorkbook.Sheet]
        let bindings: [DashboardWorkbook.Binding]
        let warnings: [String]
        let sampleBase64: Data?
    }

    private init(name: String, bytes: Data, inspection: Inspection) {
        self.name = name
        source = .upload(bytes)
        sheets = inspection.sheets
        warnings = inspection.warnings
        rows = inspection.bindings.map(Row.init(binding:))
    }

    enum Import: Equatable {
        case file(URL)
        case sample
    }

    @MainActor
    static func inspect(_ selection: Import, client: FeatureClient) async throws -> Self {
        struct Request: Encodable {
            var fileBase64: Data?
            var sample: Bool?
        }
        let input: Request
        let name: String
        switch selection {
        case let .file(url):
            guard url.pathExtension.lowercased() == "xlsx" else { throw DashboardTemplate.FileError.unreadable }
            name = url.lastPathComponent
            guard name.unicodeScalars.count <= 160,
                  name.rangeOfCharacter(from: .controlCharacters) == nil else {
                throw FieldValidationError(message: "ファイル名を160文字以内にしてください。")
            }
            let data = try await DashboardTemplate.contents(url, limit: DashboardWorkbook.limit)
            guard ReportFormat.xlsx.canPreview(data) else { throw DashboardTemplate.FileError.unreadable }
            input = Request(fileBase64: data)
        case .sample:
            name = "営業日報.xlsx"
            input = Request(sample: true)
        }
        try Task.checkCancellation()
        let data = try await client.send("POST", DashboardWorkbook.path + "/inspect", body: input,
                                         showsValidationErrors: true)
        try Task.checkCancellation()
        let inspected = try FieldJSON.decode(Inspection.self, from: data)
        guard let bytes = input.fileBase64 ?? inspected.sampleBase64, bytes.count <= DashboardWorkbook.limit,
              ReportFormat.xlsx.canPreview(bytes), !inspected.sheets.isEmpty else {
            throw FieldAPIError.invalidResponse
        }
        return WorkbookDraft(name: name, bytes: bytes, inspection: inspected)
    }

    var bindings: [DashboardWorkbook.Binding] {
        rows.map {
            var binding = $0.binding
            binding.cell = binding.address
            return binding
        }
    }

    func problem(siteIds: [String]) -> String? {
        guard (1...120).contains(rows.count) else { return "自動入力するセルを1〜120個指定してください。" }
        var seen: [String: Set<String>] = [:]
        for (i, row) in rows.enumerated() {
            let binding = row.binding
            if !sheets.contains(where: { $0.name == binding.sheet }) {
                return "\(i + 1)番目の入力先のシートを選んでください。"
            }
            if !binding.validAddress {
                return "\(i + 1)番目の入力先に「C9」のようにセル番地を入力してください。"
            }
            if !seen[binding.sheet, default: []].insert(binding.address).inserted {
                return "「\(binding.sheet)」の \(binding.address) が重複しています。"
            }
            if let id = binding.siteId, !siteIds.isEmpty, !siteIds.contains(id) {
                return "「\(binding.sheet)」の \(binding.address) は「見せる店舗」の対象外です。店舗を選び直してください。"
            }
        }
        return nil
    }

    mutating func add(_ key: DashboardWorkbook.Field) {
        guard rows.count < 120, let sheet = rows.last?.binding.sheet ?? sheets.first?.name else { return }
        rows.append(Row(binding: .init(sheet: sheet, cell: "", key: key)))
    }
}

/// 未変更のひな形は送らない。変更と削除には、編集を始めた時点の版を添える。
struct DashboardSave: Encodable {
    let draft: DashboardDraft
    let workbook: WorkbookDraft?

    private enum Keys: CodingKey { case workbook }

    private struct Change: Encodable {
        let revision: String?
        var name: String?
        var bindings: [DashboardWorkbook.Binding]?
        var fileBase64: Data?
        var remove: Bool?
    }

    func encode(to encoder: Encoder) throws {
        let previous = draft.workbook
        var input = draft
        input.id = nil
        input.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        input.workReport = draft.cards.contains("work-report") ? draft.workReport ?? .standard : nil
        input.workbook = nil
        try input.encode(to: encoder)
        var change = Change(revision: previous?.revision)
        if let workbook, input.workReport != nil {
            switch workbook.source {
            case .saved:
                guard previous?.bindings != workbook.bindings else { return }
            case .upload(let data): change.fileBase64 = data
            }
            change.name = workbook.name
            change.bindings = workbook.bindings
        } else if previous != nil {
            change.remove = true
        } else {
            return
        }
        var box = encoder.container(keyedBy: Keys.self)
        try box.encode(change, forKey: .workbook)
    }
}

struct WorkbookExport: Encodable {
    let dashboardId: String
    let revision: String
    let businessDate: String
    let format: String
    let siteIds: [String]
}
