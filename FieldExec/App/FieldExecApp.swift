import SwiftUI

@main
struct FieldExecApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    /// 起動引数 `-FieldExecDemo YES` で見本の数字を出す（シミュレーターで確かめる用）。
    @State private var model = AppModel(
        config: .fromBundle(),
        demo: UserDefaults.standard.bool(forKey: "FieldExecDemo")
    )

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .task { await model.bootstrap() }
        }
    }
}
