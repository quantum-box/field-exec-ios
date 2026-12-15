import Foundation

// 日報（お店の売上の報告）。入力欄は会社ごとのひな形から作り、提出の前の確かめ方は
// Web 版の日報入力と同じにする。

struct ReportSite: Decodable, Sendable, Equatable, Identifiable {
    let id: String
    let name: String
    let currentBusinessDate: String
    let templates: [ReportTemplate]
}

struct ReportTemplate: Decodable, Sendable, Equatable {
    struct Item: Decodable, Sendable, Equatable, Identifiable {
        let measureKey: String
        let category: String?
        let taxRateBp: Int?
        let label: String
        let required: Bool

        var id: String { "\(measureKey):\(category ?? ""):\(taxRateBp.map(String.init) ?? "")" }

        var isCount: Bool { ["transaction_count", "customer_count", "group_count"].contains(measureKey) }

        var hint: String? {
            switch measureKey {
            case "gross_sales": "値引・返品の前の税込金額"
            case "net_sales_by_tax_rate": "税率 \((taxRateBp ?? 0) / 100)% の税込売上（値引・返品の後）"
            case "payment": "値引・返品の後に受け取った金額"
            case "customer_count", "group_count", "transaction_count": "数えていなければ空欄のまま"
            default: nil
            }
        }
    }

    let key: String
    let name: String
    let currency: String
    let attachmentsRequired: Bool
    let items: [Item]
}

struct ReportMeasures: Codable, Sendable, Equatable {
    struct TaxLine: Codable, Sendable, Equatable {
        var taxCategory: String
        var taxRateBp: Int
        var netAmountMinor: Int
        var taxAmountMinor: Int
    }

    struct Payment: Codable, Sendable, Equatable {
        var paymentCategory: String
        var amountMinor: Int
    }

    var currency: String
    var grossSalesMinor = 0
    var discountMinor = 0
    var refundMinor = 0
    var taxLines: [TaxLine] = []
    var payments: [Payment] = []
    var transactionCount: Int?
    var customerCount: Int?
    var groupCount: Int?

    var netSales: Int { grossSalesMinor - discountMinor - refundMinor }
}

struct ReportAttachment: Codable, Sendable, Equatable {
    let receiptId: String
    let fileName: String?
}

struct ReportContent: Decodable, Sendable, Equatable {
    let measures: ReportMeasures
    let note: String?
    let attachments: [ReportAttachment]
}

struct WorkReport: Decodable, Sendable, Equatable {
    struct Revision: Decodable, Sendable, Equatable {
        let content: ReportContent
        let decisionReason: String?
    }

    let id: String
    let status: String
    let version: Int
    let draft: ReportContent?
    let proxySourceNote: String?
    let revisions: [Revision]

    var isEditable: Bool { status == "draft" || status == "returned" }

    var statusLabel: String {
        switch status {
        case "draft": "入力中"
        case "submitted": "確認待ち"
        case "returned": "差戻し"
        case "confirmed": "確認済み"
        default: "確認中"
        }
    }

    var content: ReportContent? { draft ?? revisions.last?.content }
}

struct ReportEntry: Decodable, Sendable, Equatable {
    struct Detail: Decodable, Sendable, Equatable { let report: WorkReport }

    let template: ReportTemplate
    let report: Detail?
}

struct SaveReportRequest: Encodable, Sendable {
    let siteId: String
    let businessDate: String
    let templateKey: String
    let expectedVersion: Int?
    let measures: ReportMeasures
    let note: String?
    let attachments: [ReportAttachment]
    let proxySourceNote: String?
    let submit: Bool
}

/// 入力欄の中身。空の欄は「未入力」で、0 とは分ける。
struct ReportForm: Codable, Sendable, Equatable {
    var amounts: [String: String] = [:]
    var note = ""

    init() {}

    init(template: ReportTemplate, content: ReportContent) {
        note = content.note ?? ""
        let measures = content.measures
        for item in template.items {
            let value: Int? = switch item.measureKey {
            case "gross_sales": measures.grossSalesMinor
            case "discount": measures.discountMinor == 0 ? nil : measures.discountMinor
            case "refund": measures.refundMinor == 0 ? nil : measures.refundMinor
            case "payment": measures.payments.first { $0.paymentCategory == item.category }?.amountMinor
            case "net_sales_by_tax_rate":
                measures.taxLines
                    .first { $0.taxCategory == item.category && $0.taxRateBp == item.taxRateBp }
                    .map { $0.netAmountMinor + $0.taxAmountMinor }
            case "transaction_count": measures.transactionCount
            case "customer_count": measures.customerCount
            case "group_count": measures.groupCount
            default: nil
            }
            if let value { amounts[item.id] = String(value) }
        }
    }

    enum Amount: Equatable {
        case empty
        case value(Int)
        case invalid
    }

    static func parse(_ raw: String?) -> Amount {
        let half = (raw ?? "").applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? ""
        let text = half.filter { !",円¥ ".contains($0) && !$0.isWhitespace }
        if text.isEmpty { return .empty }
        // 端数や指数の入力を丸めず、整数だけを受け付ける。桁は JavaScript でも正しく扱える範囲まで。
        let limit = 9_007_199_254_740_991
        guard let value = Int(text), (-limit...limit).contains(value) else { return .invalid }
        return .value(value)
    }

    func measures(_ template: ReportTemplate) -> ReportMeasures {
        var result = ReportMeasures(currency: template.currency)
        for item in template.items {
            guard case let .value(value) = Self.parse(amounts[item.id]) else { continue }
            switch item.measureKey {
            case "gross_sales": result.grossSalesMinor = value
            case "discount": result.discountMinor = value
            case "refund": result.refundMinor = value
            case "payment":
                if let category = item.category {
                    result.payments.append(.init(paymentCategory: category, amountMinor: value))
                }
            case "net_sales_by_tax_rate":
                if let category = item.category {
                    let rate = item.taxRateBp ?? 0
                    let net = Int((Double(value) * 10_000 / Double(10_000 + rate)).rounded())
                    result.taxLines.append(.init(
                        taxCategory: category, taxRateBp: rate,
                        netAmountMinor: net, taxAmountMinor: value - net
                    ))
                }
            case "transaction_count": result.transactionCount = value
            case "customer_count": result.customerCount = value
            case "group_count": result.groupCount = value
            default: break
            }
        }
        return result
    }

    /// 数字として読めない入力。下書きでも止める。そのまま送ると 0 や空になって消えてしまう。
    func unreadable(_ template: ReportTemplate) -> [String] {
        template.items
            .filter { Self.parse(amounts[$0.id]) == .invalid }
            .map { "\($0.label)は整数で入力してください。" }
    }

    /// 提出の前に直す所。空なら提出できる。サーバーも同じ決まりで確かめる。
    func issues(_ template: ReportTemplate, attachments: Int) -> [String] {
        var issues = unreadable(template)
        var negative = false
        for item in template.items {
            switch Self.parse(amounts[item.id]) {
            case .invalid: break
            case .empty: if item.required { issues.append("\(item.label)を入力してください。") }
            case let .value(value): if value < 0 { negative = true }
            }
        }
        if negative { issues.append("マイナスは入力できません。") }
        let measures = measures(template)
        let net = measures.netSales
        if net < 0 { issues.append("値引と返品の合計が売上を超えています。") }
        func mismatch(_ name: String, _ amounts: [Int]) {
            let total = amounts.reduce(0, +)
            guard !amounts.isEmpty, total != net else { return }
            issues.append(
                "\(name)の合計 \(Formatters.jpy(Double(total))) が純売上 \(Formatters.jpy(Double(net))) と合いません"
                    + "（差 \(Formatters.jpy(Double(total - net)))）。"
            )
        }
        mismatch("決済の内訳", measures.payments.map(\.amountMinor))
        mismatch("税率別の売上", measures.taxLines.map { $0.netAmountMinor + $0.taxAmountMinor })
        if template.attachmentsRequired && attachments == 0 {
            issues.append("この日報は資料の添付が要ります。下書きを保存し、パソコンの Field で添付して提出してください。")
        }
        return issues
    }
}
