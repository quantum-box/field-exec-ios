import SwiftUI

struct ReservationsView: View {
    @State private var model: ReservationsModel
    let tenant: Tenant

    init(tenant: Tenant, client: FeatureClient) {
        self.tenant = tenant
        _model = State(initialValue: ReservationsModel(client: client))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                DayStepper(day: model.day) { next in Task { await model.show(next) } }
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("予約")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { AccountMenu(tenant: tenant) }
        }
        .task { await model.refresh() }
    }

    @ViewBuilder
    private var content: some View {
        switch model.load {
        case .loading: ProgressView("読み込み中…")
        case .forbidden:
            ProblemView(message: "予約を見る権限がありません。管理者に確認してください。") { await model.refresh() }
        case .failed:
            ProblemView(message: "予約を読めませんでした。電波の良い所でもう一度お試しください。") { await model.refresh() }
        case let .ready(items, unread):
            List {
                if items.isEmpty {
                    Text("この日の予約はありません。").foregroundStyle(.secondary)
                }
                ForEach(items) { ReservationRow(reservation: $0) }
                if unread > 0 {
                    Text("ほかに \(unread) 件あります。パソコンの Field で確認してください。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .refreshable { await model.refresh() }
        }
    }
}

struct ReservationRow: View {
    let reservation: Reservation

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(FieldDay.time(iso: reservation.startsAt)).font(.headline).monospacedDigit()
                Text("〜\(FieldDay.time(iso: reservation.endsAt))")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .frame(minWidth: 52, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                Text(reservation.customerName?.nilIfEmpty ?? "お名前なし").font(.body.weight(.medium))
                HStack(spacing: 8) {
                    Text(reservation.statusLabel)
                    if let quantity = reservation.quantity, quantity > 1 { Text("数量 \(quantity)") }
                    Text(reservation.reservationNumber).lineLimit(1)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                if let notes = reservation.notes?.nilIfEmpty {
                    Text(notes).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if let url = reservation.phoneURL {
                Link(destination: url) {
                    Image(systemName: "phone.fill").frame(width: 44, height: 44)
                }
                .accessibilityLabel("\(reservation.customerName ?? "お客さま")に電話する")
            }
        }
    }
}

/// 前の日・次の日へ動かし、日付を押すとカレンダーで選べる。
struct DayStepper: View {
    let day: Date
    var latest: Date?
    let onChange: @MainActor (Date) -> Void

    var body: some View {
        HStack {
            Button { onChange(FieldDay.adding(days: -1, to: day)) } label: {
                Image(systemName: "chevron.left").frame(width: 44, height: 44)
            }
            .accessibilityLabel("前の日")
            Spacer()
            DatePicker(
                "日付",
                selection: Binding(get: { day }, set: { onChange($0) }),
                in: ...(latest ?? .distantFuture),
                displayedComponents: .date
            )
            .labelsHidden()
            .environment(\.timeZone, FieldDay.timeZone)
            .environment(\.locale, Locale(identifier: "ja_JP"))
            Spacer()
            Button { onChange(FieldDay.adding(days: 1, to: day)) } label: {
                Image(systemName: "chevron.right").frame(width: 44, height: 44)
            }
            .disabled(latest.map { day >= $0 } ?? false)
            .accessibilityLabel("次の日")
        }
        .padding(.horizontal, 12)
    }
}
