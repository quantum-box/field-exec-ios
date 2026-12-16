import SwiftUI

struct ShiftsView: View {
    @State private var model: ShiftsModel
    let tenant: Tenant

    init(tenant: Tenant, client: FeatureClient) {
        self.tenant = tenant
        _model = State(initialValue: ShiftsModel(client: client))
    }

    var body: some View {
        NavigationStack {
            Group {
                switch model.load {
                case .loading: ProgressView("読み込み中…")
                case let .problem(problem): ProblemView(message: problem.message) { await model.refresh() }
                case let .ready(days):
                    List(days) { day in ShiftDayRow(day: day) }
                        .refreshable { await model.refresh() }
                }
            }
            .navigationTitle("自分のシフト")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { AccountMenu(tenant: tenant) }
        }
        .task { await model.refresh() }
    }
}

struct ShiftDayRow: View {
    let day: ShiftDay

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(FieldDay.label(day.date))
                .foregroundStyle(day.shifts.isEmpty ? .secondary : .primary)
            Spacer()
            if day.shifts.isEmpty {
                Text("予定なし").foregroundStyle(.secondary)
            } else {
                VStack(alignment: .trailing, spacing: 6) {
                    ForEach(day.shifts) { shift in
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(shift.span).font(.body.weight(.semibold)).monospacedDigit()
                            if let minutes = shift.breakMinutes, minutes > 0 {
                                Text("休憩 \(minutes)分").font(.caption).foregroundStyle(.secondary)
                            }
                            if let notes = shift.notes?.nilIfEmpty {
                                Text(notes).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
