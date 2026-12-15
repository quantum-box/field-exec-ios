import SwiftUI

struct TimecardView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: TimecardModel
    let tenant: Tenant

    init(tenant: Tenant, client: FeatureClient) {
        self.tenant = tenant
        _model = State(initialValue: TimecardModel(client: client))
    }

    var body: some View {
        NavigationStack {
            Group {
                switch model.load {
                case .loading: ProgressView("読み込み中…")
                case let .problem(problem): ProblemView(message: problem.message) { await model.refresh() }
                case .ready:
                    ScrollView { TimecardContent(model: model) }
                        .refreshable { await model.refresh() }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("タイムカード")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { AccountMenu(tenant: tenant) }
        }
        .task { await model.refresh() }
        .onChange(of: scenePhase) { _, phase in
            // ほかの端末で打刻しているかもしれないので、戻るたびに読み直す。
            if phase == .active { Task { await model.refresh() } }
        }
    }
}

struct TimecardContent: View {
    let model: TimecardModel

    var body: some View {
        let today = FieldDay.ymd(Date())
        VStack(spacing: 20) {
            TimelineView(.periodic(from: .now, by: 15)) { context in
                VStack(spacing: 2) {
                    Text(FieldDay.label(context.date))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(FieldDay.time(context.date))
                        .font(.system(size: 60, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
            }
            VStack(spacing: 4) {
                Text(model.status.label(today: today)).font(.headline)
                Text(model.status.detail(today: today))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                ForEach(PunchAction.allCases, id: \.self) { action in
                    button(action)
                }
            }
            if let message = model.message {
                Label(message, systemImage: "checkmark.circle.fill")
                    .font(.subheadline)
                    .foregroundStyle(.green)
            }
            if let failure = model.failure {
                Text(failure).font(.subheadline).foregroundStyle(.red)
            }
            if !model.history.isEmpty { records }
            Text("時刻はサーバーの時計で記録されます。打ち間違えたときは、人事担当者に修正を依頼してください。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .padding(16)
    }

    @ViewBuilder
    private func button(_ action: PunchAction) -> some View {
        let enabled = model.pending == nil && model.status.actions.contains(action)
        Button {
            Task { await model.punch(action) }
        } label: {
            Label(model.pending == action ? "送信中…" : action.title, systemImage: action.systemImage)
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 52)
        }
        .buttonStyle(.borderedProminent)
        .disabled(!enabled)
        .sensoryFeedback(.success, trigger: model.message) { _, new in new == action.done }
    }

    private var records: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("最近の記録")
                .font(.subheadline.weight(.medium))
                .padding(.bottom, 8)
            ForEach(model.history) { item in
                HStack {
                    Text(FieldDay.date(ymd: item.date).map(FieldDay.label) ?? item.date)
                    Spacer()
                    Text("\(FieldDay.time(iso: item.clockIn))〜\(item.clockOut.map { FieldDay.time(iso: $0) } ?? "")")
                        .monospacedDigit()
                    Text("休憩 \(item.breakMinutes)分")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 68, alignment: .trailing)
                }
                .font(.subheadline)
                .padding(.vertical, 10)
                if item.id != model.history.last?.id { Divider() }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 12))
    }
}
