import Foundation
import Observation

/// 打刻の記録。時刻はサーバーの時計で決まる。
struct Attendance: Decodable, Sendable, Equatable, Identifiable {
    let id: String
    let date: String
    let clockIn: String
    let clockOut: String?
    let breakMinutes: Int
    let breakStartedAt: String?
}

enum PunchAction: String, CaseIterable, Sendable {
    case clockIn = "clock-in"
    case breakStart = "break-start"
    case breakEnd = "break-end"
    case clockOut = "clock-out"

    var title: String {
        switch self {
        case .clockIn: "出勤"
        case .breakStart: "休憩開始"
        case .breakEnd: "休憩終了"
        case .clockOut: "退勤"
        }
    }

    var systemImage: String {
        switch self {
        case .clockIn: "arrow.right.to.line"
        case .breakStart: "cup.and.saucer.fill"
        case .breakEnd: "play.fill"
        case .clockOut: "arrow.left.to.line"
        }
    }

    var done: String {
        switch self {
        case .clockIn: "出勤を記録しました。"
        case .breakStart: "休憩に入りました。"
        case .breakEnd: "休憩を終えました。"
        case .clockOut: "退勤を記録しました。"
        }
    }
}

/// いまの打刻の状態。Web 版のタイムカードと同じ決まり。
enum TimecardStatus: Equatable, Sendable {
    case off(latest: Attendance?)
    case working(Attendance)
    case onBreak(Attendance)
    /// 退勤していない出勤が 2 件以上ある。本人には直せない。
    case ambiguous(Int)

    init(history: [Attendance]) {
        let open = history.filter { $0.clockOut == nil }
        if open.count > 1 {
            self = .ambiguous(open.count)
        } else if let current = open.first {
            self = current.breakStartedAt == nil ? .working(current) : .onBreak(current)
        } else {
            self = .off(latest: history.first)
        }
    }

    var actions: Set<PunchAction> {
        switch self {
        case .off: [.clockIn]
        case .working: [.breakStart, .clockOut]
        case .onBreak: [.breakEnd, .clockOut]
        case .ambiguous: []
        }
    }

    func label(today: String) -> String {
        switch self {
        case let .off(latest): latest?.date == today ? "退勤済み" : "未出勤"
        case .working: "出勤中"
        case .onBreak: "休憩中"
        case .ambiguous: "要確認"
        }
    }

    func detail(today: String) -> String {
        switch self {
        case let .off(latest):
            if let latest, latest.date == today, let out = latest.clockOut {
                return "\(FieldDay.time(iso: out)) に退勤しました。"
            }
            return "まだ出勤していません。"
        case let .working(open):
            return "\(FieldDay.time(iso: open.clockIn)) から勤務中（休憩 \(open.breakMinutes)分）"
        case let .onBreak(open):
            return "\(FieldDay.time(iso: open.breakStartedAt ?? open.clockIn)) から休憩中（これまでの休憩 \(open.breakMinutes)分）"
        case let .ambiguous(count):
            return "退勤していない出勤が \(count) 件あります。人事担当者に修正を依頼してください。"
        }
    }

    /// 押し直しのキーを使ってよい状態かの印。読み直して変わっていれば、前の打刻は記録済み。
    var punchContext: String {
        switch self {
        case let .off(latest): "off:\(latest?.id ?? ""):\(latest?.clockOut ?? "")"
        case let .working(open): "working:\(open.id):\(open.breakMinutes)"
        case let .onBreak(open): "break:\(open.id):\(open.breakStartedAt ?? "")"
        case let .ambiguous(count): "ambiguous:\(count)"
        }
    }
}

/// 本人の記録（打刻・シフト）を読めなかった理由。
enum OwnRecordProblem: Equatable, Sendable {
    case notLinked
    case retired
    case failed

    init(_ error: Error) {
        switch error as? FieldAPIError {
        case .http(404): self = .notLinked
        case .forbidden: self = .retired
        default: self = .failed
        }
    }

    var message: String {
        switch self {
        case .notLinked: "このログインはスタッフ情報と紐付いていません。人事担当者に紐付けを依頼してください。"
        case .retired: "この会社のスタッフとして使えない状態です。人事担当者に確認してください。"
        case .failed: "読み込めませんでした。電波の良い所でもう一度お試しください。"
        }
    }
}

@MainActor
@Observable
final class TimecardModel {
    enum Load: Equatable {
        case loading
        case problem(OwnRecordProblem)
        case ready
    }

    static let path = "/v1/erp/hrm/me/attendance"

    private(set) var load: Load = .loading
    private(set) var history: [Attendance] = []
    private(set) var pending: PunchAction?
    private(set) var message: String?
    private(set) var failure: String?

    private let client: FeatureClient
    private var keys: [PunchAction: String] = [:]
    private var keyContext: String?

    init(client: FeatureClient) { self.client = client }

    var status: TimecardStatus { TimecardStatus(history: history) }

    /// 読めたら true。
    @discardableResult
    func refresh() async -> Bool {
        do {
            struct Page: Decodable { let items: [Attendance] }
            let page = try await client.get(Page.self, Self.path, [("limit", "10")])
            history = page.items
            load = .ready
            return true
        } catch FieldAPIError.unauthorized {
            client.onSessionExpired()
        } catch {
            let problem = OwnRecordProblem(error)
            // 通信の失敗だけなら、前に読めた状態を残す。
            if problem != .failed || load != .ready { load = .problem(problem) }
            else { failure = problem.message }
        }
        return false
    }

    /// 同じキーで送り直すとサーバーは最初の記録を返すので、返事を失って押し直しても二重にならない。
    func punch(_ action: PunchAction) async {
        guard pending == nil, status.actions.contains(action) else { return }
        pending = action
        message = nil
        failure = nil
        defer { pending = nil }
        let context = status.punchContext
        if keyContext != context {
            keys = [:]
            keyContext = context
        }
        let key = keys[action] ?? UUID().uuidString
        keys[action] = key
        do {
            _ = try await client.send("POST", "/v1/erp/hrm/me/\(action.rawValue)", body: ["requestId": key])
            // 読み直せるまでは、同じボタンがまた押せる。そのときは同じキーで送る。
            if await refresh() { keys[action] = nil }
            message = action.done
        } catch FieldAPIError.unauthorized {
            client.onSessionExpired()
        } catch {
            // ほかの端末で打刻されたかもしれないので、状態も読み直す。
            await refresh()
            failure = "\(action.title)を記録できませんでした。もう一度押すと、二重に記録せずに送り直します。"
        }
    }
}
