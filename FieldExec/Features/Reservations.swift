import Foundation
import Observation

struct Reservation: Decodable, Sendable, Equatable, Identifiable {
    let id: String
    let reservationNumber: String
    let startsAt: String
    let endsAt: String
    let status: String
    let customerName: String?
    let customerPhone: String?
    let quantity: Int?
    let notes: String?

    /// 取り消した予約と断った予約は、その日の仕事にならないので出さない。
    var isActive: Bool { status != "cancelled" && status != "rejected" }

    var statusLabel: String {
        switch status {
        case "requested": "承認待ち"
        case "payment_pending": "決済待ち"
        case "confirmed": "確定"
        case "change_requested": "変更依頼"
        case "cancel_requested": "取消依頼"
        case "no_show": "無断不参加"
        case "completed": "完了"
        case "waiting": "待機"
        case "admin_review": "管理者確認"
        case "suspended": "受付停止"
        default: "確認中"
        }
    }

    var phoneURL: URL? {
        let digits = (customerPhone ?? "").filter { $0.isASCII && ($0.isNumber || $0 == "+") }
        return digits.isEmpty ? nil : URL(string: "tel:\(digits)")
    }
}

@MainActor
@Observable
final class ReservationsModel {
    enum Load: Equatable {
        case loading
        case forbidden
        case failed
        /// unread は、件数が多すぎて読まなかった予約の数。
        case ready([Reservation], unread: Int)
    }

    static let path = "/v1/erp/reservations"
    static let limit = 200

    private(set) var load: Load = .loading
    private(set) var day: Date
    private let client: FeatureClient

    init(client: FeatureClient, now: Date = Date()) {
        self.client = client
        day = FieldDay.calendar.startOfDay(for: now)
    }

    func show(_ next: Date) async {
        day = FieldDay.calendar.startOfDay(for: next)
        load = .loading
        await refresh()
    }

    func refresh() async {
        let wanted = day
        do {
            struct Page: Decodable {
                let items: [Reservation]
                let total: Int
            }
            let page = try await client.get(Page.self, Self.path, [
                ("from", ISODate.string(wanted)),
                ("to", ISODate.string(FieldDay.adding(days: 1, to: wanted))),
                ("limit", String(Self.limit)), ("offset", "0"),
            ])
            // 読んでいる間に日を替えたら、古い結果は捨てる。
            guard wanted == day else { return }
            load = .ready(
                page.items.filter(\.isActive).sorted {
                    (ISODate.parse($0.startsAt) ?? .distantPast) < (ISODate.parse($1.startsAt) ?? .distantPast)
                },
                unread: max(0, page.total - page.items.count)
            )
        } catch FieldAPIError.unauthorized {
            client.onSessionExpired()
        } catch {
            guard wanted == day else { return }
            load = error as? FieldAPIError == .forbidden ? .forbidden : .failed
        }
    }
}
