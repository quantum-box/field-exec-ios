import Foundation
import Observation

struct Shift: Decodable, Sendable, Equatable, Identifiable {
    let id: String
    let date: String
    let startTime: String
    let endTime: String
    let breakMinutes: Int?
    let notes: String?

    /// 「09:00〜18:00」。API の時刻は「09:00:00」。
    var span: String { "\(startTime.prefix(5))〜\(endTime.prefix(5))" }
}

struct ShiftDay: Equatable, Identifiable, Sendable {
    let date: Date
    let shifts: [Shift]
    var id: Date { date }

    static func days(from start: Date, count: Int, shifts: [Shift]) -> [ShiftDay] {
        (0..<count).map { offset in
            let date = FieldDay.adding(days: offset, to: start)
            let key = FieldDay.ymd(date)
            return ShiftDay(
                date: date,
                shifts: shifts.filter { $0.date == key }.sorted { $0.startTime < $1.startTime }
            )
        }
    }
}

@MainActor
@Observable
final class ShiftsModel {
    enum Load: Equatable {
        case loading
        case problem(OwnRecordProblem)
        case ready([ShiftDay])
    }

    static let path = "/v1/erp/hrm/me/shifts"
    static let dayCount = 14

    private(set) var load: Load = .loading
    private let client: FeatureClient

    init(client: FeatureClient) { self.client = client }

    func refresh(now: Date = Date()) async {
        do {
            struct Page: Decodable { let items: [Shift] }
            let page = try await client.get(Page.self, Self.path, [
                ("startDate", FieldDay.ymd(now)),
                ("endDate", FieldDay.ymd(FieldDay.adding(days: Self.dayCount - 1, to: now))),
            ])
            load = .ready(ShiftDay.days(from: now, count: Self.dayCount, shifts: page.items))
        } catch FieldAPIError.unauthorized {
            client.onSessionExpired()
        } catch {
            let problem = OwnRecordProblem(error)
            if case .ready = load, problem == .failed { return }
            load = .problem(problem)
        }
    }
}
