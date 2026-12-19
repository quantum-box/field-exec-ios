import Foundation
import Observation
import UIKit
import UserNotifications

/// 通知を押したときに開く所。Field の API が送る通知の `field` の中身。
/// 例：`{"aps":{…},"field":{"tenantId":"tn_…","screen":"reports","businessDate":"2026-12-18"}}`
struct PushRoute: Equatable, Sendable {
    let tenantId: String
    /// 店舗別の日次PLを開く日。「2026-12-18」。無ければ会社を開くだけ。
    let businessDate: String?

    init(tenantId: String, businessDate: String?) {
        self.tenantId = tenantId
        self.businessDate = businessDate
    }

    init?(userInfo: [AnyHashable: Any]) {
        guard let field = userInfo["field"] as? [String: Any],
              let tenantId = (field["tenantId"] as? String)?.nilIfEmpty
        else { return nil }
        self.tenantId = tenantId
        let date = (field["businessDate"] as? String).flatMap { FieldDay.date(ymd: $0) != nil ? $0 : nil }
        businessDate = (field["screen"] as? String) == "reports" ? date : nil
    }
}

/// 通知の受け口。端末の宛先（デバイストークン）を Field に知らせ、押された通知を画面に渡す。
/// 宛先は「アカウント × 会社」ごとに知らせる。サインアウトしたら、その人の分を外す。
@MainActor
@Observable
final class PushCenter {
    static let shared = PushCenter()

    nonisolated static func path(_ token: String) -> String { "/v1/field/me/mobile-app/push-devices/\(token)" }

    /// どちらの APNs に送ってもらうか。開発のビルドは sandbox。
    static var environment: String {
        #if DEBUG
        "sandbox"
        #else
        "production"
        #endif
    }

    /// 押された通知。RootView が受け取って AppModel に渡す。
    var pending: PushRoute?

    private(set) var deviceToken: String?
    /// いま開いている会社。宛先があとから届いたら、ここに知らせる。
    private var current: (accountId: String, client: FeatureClient)?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// 会社を開いたとき。通知を許してもらい、宛先を知らせる。
    /// 許可を聞くのは最初の 1 回だけ（2 回目からは iOS が聞かずに答える）。
    func open(accountId: String, client: FeatureClient) async {
        current = (accountId, client)
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        guard granted else { return }
        UIApplication.shared.registerForRemoteNotifications()
        await registerCurrent()
    }

    func didRegister(_ token: Data) async {
        deviceToken = token.map { String(format: "%02x", $0) }.joined()
        await registerCurrent()
    }

    /// サインアウトする前に、その人の宛先を全部の会社から外す。読めなくても、手元の記録は消す。
    func signOut(accountId: String, http: FieldHTTP) async {
        var all = registrations
        let tenants = all.removeValue(forKey: accountId) ?? []
        registrations = all
        if current?.accountId == accountId { current = nil }
        guard let token = deviceToken else { return }
        for tenant in tenants {
            _ = try? await http.send(FieldRequest(method: "DELETE", path: Self.path(token), tenant: tenant))
        }
    }

    private func registerCurrent() async {
        guard let token = deviceToken, let (accountId, client) = current else { return }
        // 会社が通知を使っていない（403 など）ときは、黙って何もしない。
        guard (try? await client.send("PUT", Self.path(token), body: ["environment": Self.environment])) != nil
        else { return }
        var all = registrations
        var tenants = all[accountId] ?? []
        if !tenants.contains(client.tenant) { tenants.append(client.tenant) }
        all[accountId] = tenants
        registrations = all
    }

    private static let registrationsKey = "FieldExec.pushRegistrations"

    /// 宛先を知らせた会社。アカウントごと。
    private var registrations: [String: [TenantHeaders]] {
        get {
            defaults.data(forKey: Self.registrationsKey)
                .flatMap { try? JSONDecoder().decode([String: [TenantHeaders]].self, from: $0) } ?? [:]
        }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: Self.registrationsKey) }
    }
}

/// 通知の宛先と、押された通知を受け取る。
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { @MainActor in await PushCenter.shared.didRegister(deviceToken) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // シミュレーターや、通知の設定がない署名では届かない。通知が来ないだけで、ほかは動く。
    }

    /// アプリを開いているときも、上に出す。
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let route = PushRoute(userInfo: response.notification.request.content.userInfo)
        if let route { Task { @MainActor in PushCenter.shared.pending = route } }
        completionHandler()
    }
}
