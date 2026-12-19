import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        content
            .alert(
                "サインインできませんでした",
                isPresented: Binding(
                    // サインインの画面では画面の中に出すので、ほかの画面（アカウントを足したとき）だけ。
                    get: { app.signInError != nil && app.phase != .signedOut },
                    set: { if !$0 { app.signInError = nil } }
                )
            ) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(app.signInError ?? "")
            }
    }

    @ViewBuilder
    private var content: some View {
        switch app.phase {
        case .starting:
            ProgressView()
        case .needsConfig:
            NeedsConfigView()
        case .signedOut:
            SignInView()
        case .choosingTenant:
            TenantPickerView()
                // アカウントを替えたら、その人の会社を読み直す。
                .id(app.accountId ?? "demo")
        case let .ready(tenant):
            MainView(tenant: tenant)
                // 会社やアカウントを替えたら、画面の状態も作り直す。
                .id([app.accountId ?? "demo", tenant.id].joined(separator: ":"))
        }
    }
}

struct SignInView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "square.grid.2x2.fill")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
            VStack(spacing: 8) {
                Text("Field")
                    .font(.largeTitle.bold())
                Text("打刻・シフト・日報・予約・会社の数字。\nあなたの仕事に要る画面だけが出ます。")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !app.accounts.isEmpty {
                savedAccounts
            }
            if let error = app.signInError {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }
            Button {
                Task { await app.signIn() }
            } label: {
                Group {
                    if app.signingIn {
                        ProgressView()
                    } else {
                        Text(app.accounts.isEmpty ? "サインイン" : "別のアカウントでサインイン")
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(app.signingIn)
            demoAccountButton
            #if DEBUG
            Button("見本の数字で試す") { app.startDemo() }
                .font(.callout)
            #endif
        }
        .padding(24)
    }

    /// メールアドレスなしで、デモの会社の本物の画面を見る。デモのアカウントが残っていれば出さない。
    @ViewBuilder
    private var demoAccountButton: some View {
        if !app.accounts.contains(where: \.isPublicDemo) {
            VStack(spacing: 6) {
                Button {
                    Task { await app.signInDemoAccount() }
                } label: {
                    Text("デモの会社で試す")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
                .disabled(app.signingIn)
                Text("メールアドレスなしで、飲食店のデモの会社のダッシュボードやレポートを見られます。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    /// この端末に残っているアカウント。押すとサインインし直さずに入れる。
    private var savedAccounts: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("この端末のアカウント")
                .font(.footnote)
                .foregroundStyle(.secondary)
            ForEach(app.accounts) { account in
                Button {
                    app.switchAccount(to: account.id)
                } label: {
                    HStack {
                        Image(systemName: "person.crop.circle")
                        Text(account.email)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                }
                .buttonStyle(.bordered)
            }
        }
    }
}

/// Config.xcconfig を作らずにビルドしたとき。
struct NeedsConfigView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("設定が足りません")
                .font(.title2.bold())
            Text("Config/Config.xcconfig を作って、次の値を入れてからビルドしてください。くわしくは README を見てください。")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(app.config.missingKeys, id: \.self) { key in
                    Text("・\(key)").font(.callout.monospaced())
                }
            }
            Button("見本の数字で試す") { app.startDemo() }
                .buttonStyle(.bordered)
            Spacer()
        }
        .padding(24)
    }
}
