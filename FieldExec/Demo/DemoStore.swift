import Foundation

/// 見本の会社の、動く部分（出す画面・打刻・シフト・日報・予約）。値はすべて架空のもの。
/// 会社によって出る画面が違うので、管理者の出し分けを見本でも確かめられる。
actor DemoStore {
    /// 会社ごとに分ける。別の会社の打刻や日報は出さない。
    private var attendance: [String: [[String: Any]]] = [:]
    private var reports: [String: [String: Any]] = [:]

    func answer(_ request: FieldRequest, now: Date) throws -> Data? {
        let query = Dictionary(request.query.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { $1 })
        let company = request.tenant.operatorId
        let body: Any
        switch request.path {
        case FieldAPI.myFeaturesPath:
            body = ["features": request.tenant.operatorId == DemoFieldHTTP.tenant.id
                ? AppFeature.allCases.map(\.rawValue)
                : [AppFeature.timecard, .myShifts, .workReports].map(\.rawValue)]
        case "/v1/erp/hrm/me/attendance":
            body = ["items": (attendance[company] ?? []) + [yesterday(now)]]
        case "/v1/erp/hrm/me/shifts":
            body = ["items": shifts(now)]
        case "/v1/erp/reservations":
            // ダッシュボードの「今日の予約」は件数だけ、予約の画面は一覧を読む。
            let items = reservations(from: query["from"].flatMap(ISODate.parse) ?? now)
            body = ["items": query["limit"] == "1" ? [] : items, "total": items.count]
        case "/v1/erp/work-reports/sites":
            body = ["sites": [site("s1", "駅前店", now), site("s2", "本店", now)]]
        case "/v1/erp/work-reports/entry":
            let key = "\(company):\(query["siteId"] ?? ""):\(query["businessDate"] ?? "")"
            var entry: [String: Any] = ["template": Self.template, "plannedStatus": "open"]
            if let report = reports[key] { entry["report"] = ["report": report] }
            body = entry
        case "/v1/erp/work-reports" where request.method == "POST":
            body = ["report": saveReport(request), "issues": [], "unchanged": false] as [String: Any]
        case let path where path.hasPrefix("/v1/erp/hrm/me/") && request.method == "POST":
            body = try punch(String(path.dropFirst("/v1/erp/hrm/me/".count)), company, now)
        default:
            return nil
        }
        return try JSONSerialization.data(withJSONObject: body)
    }

    private func punch(_ action: String, _ company: String, _ now: Date) throws -> [String: Any] {
        var items = attendance[company] ?? []
        defer { attendance[company] = items }
        let time = ISODate.string(now)
        if action == PunchAction.clockIn.rawValue {
            items.insert([
                "id": UUID().uuidString, "date": FieldDay.ymd(now), "clockIn": time, "breakMinutes": 0,
            ], at: 0)
        } else {
            guard var open = items.first, open["clockOut"] == nil else { throw FieldAPIError.http(409) }
            switch action {
            case PunchAction.breakStart.rawValue: open["breakStartedAt"] = time
            case PunchAction.breakEnd.rawValue: open["breakStartedAt"] = nil
            default:
                open["breakStartedAt"] = nil
                open["clockOut"] = time
            }
            items[0] = open
        }
        return items[0]
    }

    private func saveReport(_ request: FieldRequest) -> [String: Any] {
        let saved = request.body
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let key = "\(request.tenant.operatorId):\(saved["siteId"] ?? ""):\(saved["businessDate"] ?? "")"
        let content: [String: Any] = [
            "measures": saved["measures"] ?? [:], "note": saved["note"] ?? "", "attachments": [],
        ]
        let submitted = saved["submit"] as? Bool == true
        var report: [String: Any] = [
            "id": key, "status": submitted ? "submitted" : "draft",
            "version": ((reports[key]?["version"] as? Int) ?? 0) + 1,
            "revisions": submitted ? [["content": content]] : [],
        ]
        if !submitted { report["draft"] = content }
        reports[key] = report
        return report
    }

    private func at(_ day: Date, _ hour: Int, _ minute: Int = 0) -> String {
        let start = FieldDay.calendar.startOfDay(for: day)
        return ISODate.string(start.addingTimeInterval(Double(hour * 3600 + minute * 60)))
    }

    private func yesterday(_ now: Date) -> [String: Any] {
        let day = FieldDay.adding(days: -1, to: now)
        return [
            "id": "a0", "date": FieldDay.ymd(day), "clockIn": at(day, 9, 2),
            "clockOut": at(day, 18, 5), "breakMinutes": 60,
        ]
    }

    private func shifts(_ now: Date) -> [[String: Any]] {
        [0, 1, 3, 4, 7, 8, 10, 11].map { offset in
            let late = offset % 3 == 1
            return [
                "id": "shift\(offset)", "date": FieldDay.ymd(FieldDay.adding(days: offset, to: now)),
                "startTime": late ? "13:00:00" : "09:00:00", "endTime": late ? "22:00:00" : "18:00:00",
                "breakMinutes": 60,
            ]
        }
    }

    private func reservations(from day: Date) -> [[String: Any]] {
        [
            ("1", 11, 30, "見本 花子", "confirmed", 2, "窓側の席を希望"),
            ("2", 12, 0, "試験 太郎", "confirmed", 4, ""),
            ("3", 18, 0, "例示 次郎", "requested", 3, ""),
            ("4", 19, 30, "見本 三郎", "confirmed", 6, "誕生日のお祝い"),
        ].map { id, hour, minute, name, status, quantity, notes in
            [
                "id": id, "reservationNumber": "R-000\(id)", "startsAt": at(day, hour, minute),
                "endsAt": at(day, hour + 1, minute), "status": status, "customerName": name,
                "customerPhone": "000-0000-000\(id)", "quantity": quantity, "notes": notes,
            ]
        }
    }

    private func site(_ id: String, _ name: String, _ now: Date) -> [String: Any] {
        ["id": id, "name": name, "currentBusinessDate": FieldDay.ymd(now), "templates": [Self.template]]
    }

    private static var template: [String: Any] {
        func item(_ key: String, _ label: String, category: String? = nil, required: Bool = false) -> [String: Any] {
            var item: [String: Any] = ["measureKey": key, "label": label, "required": required]
            item["category"] = category
            return item
        }
        return [
            "key": "daily", "name": "お店の日報", "currency": "JPY", "attachmentsRequired": false,
            "items": [
                item("gross_sales", "売上", required: true), item("discount", "値引"),
                item("payment", "現金", category: "cash"), item("payment", "カード", category: "card"),
                item("customer_count", "客数"),
            ],
        ]
    }
}
