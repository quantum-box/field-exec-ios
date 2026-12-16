import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        switch app.phase {
        case .starting:
            ProgressView()
        case .needsConfig:
            NeedsConfigView()
        case .signedOut:
            SignInView()
        case .choosingTenant:
            TenantPickerView()
        case let .ready(tenant):
            MainView(tenant: tenant)
                // 会社を替えたら、画面の状態も作り直す。
                .id(tenant.id + (app.isDemo ? "-demo" : ""))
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
                    if app.signingIn { ProgressView() } else { Text("サインイン") }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(app.signingIn)
            #if DEBUG
            Button("見本の数字で試す") { app.startDemo() }
                .font(.callout)
            #endif
        }
        .padding(24)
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
