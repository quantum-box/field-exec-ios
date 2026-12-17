import Foundation
import Observation

/// アプリ全体の状態：サインインしているか、どの会社を見ているか。
@MainActor
@Observable
final class AppModel {
    enum Phase: Equatable {
        case starting
        /// Config.xcconfig の値が足りない。
        case needsConfig
        case signedOut
        case choosingTenant
        case ready(Tenant)
    }

    let config: AppConfig
    private(set) var phase: Phase = .starting
    private(set) var isDemo: Bool
    private(set) var email: String?
    private(set) var signingIn = false
    var signInError: String?

    private let sessionStore: SessionStore
    private let demoHTTP = DemoFieldHTTP()
    private let webSignIn = WebSignIn()
    private let defaults: UserDefaults

    init(config: AppConfig, demo: Bool = false, defaults: UserDefaults = .standard) {
        self.config = config
        self.isDemo = demo
        self.defaults = defaults
        self.sessionStore = SessionStore(config: config)
    }

    /// API への出入り口。見本のときは決まった JSON を返すものを使う。
    var http: FieldHTTP {
        guard !isDemo, let baseURL = config.apiBaseURL else { return demoHTTP }
        return LiveFieldHTTP(baseURL: baseURL, sessionStore: sessionStore)
    }

    /// 会社の一覧を読むときのヘッダー。
    var listHeaders: TenantHeaders {
        isDemo
            ? DemoFieldHTTP.headers
            : TenantHeaders(operatorId: config.listOperatorId, platformId: config.platformId)
    }

    func headers(for tenant: Tenant) -> TenantHeaders {
        tenant.headers(defaultPlatformId: isDemo ? DemoFieldHTTP.headers.platformId : config.platformId)
    }

    func bootstrap() async {
        guard phase == .starting else { return }
        if isDemo {
            email = "demo@example.com"
            phase = savedTenant.map(Phase.ready) ?? .choosingTenant
            return
        }
        guard config.isComplete else {
            phase = .needsConfig
            return
        }
        guard let tokens = await sessionStore.current else {
            phase = .signedOut
            return
        }
        email = tokens.email
        phase = savedTenant.map(Phase.ready) ?? .choosingTenant
    }

    func signIn() async {
        guard !signingIn else { return }
        signingIn = true
        signInError = nil
        defer { signingIn = false }
        do {
            let tokens = try await webSignIn.signIn(config: config)
            await sessionStore.store(tokens)
            email = tokens.email
            phase = savedTenant.map(Phase.ready) ?? .choosingTenant
        } catch AuthError.cancelled {
            // やめただけなので、何も出さない。
        } catch {
            signInError = (error as? LocalizedError)?.errorDescription ?? AuthError.network.errorDescription
        }
    }

    /// 設定がなくても、見本の数字で画面を見られるようにする。
    func startDemo() {
        isDemo = true
        email = "demo@example.com"
        phase = .choosingTenant
    }

    func choose(_ tenant: Tenant) {
        savedTenant = tenant
        phase = .ready(tenant)
    }

    func switchTenant() {
        ReportFiles.shared.clear()
        phase = .choosingTenant
    }

    func signOut() async {
        ReportDraftStore.clearAll(defaults)
        await leave()
    }

    private func leave() async {
        ReportFiles.shared.clear()
        savedTenant = nil
        email = nil
        if isDemo {
            isDemo = false
            phase = config.isComplete ? .signedOut : .needsConfig
            return
        }
        await sessionStore.signOut()
        phase = .signedOut
    }

    /// サインインが切れた（更新もできなかった）。自分で出たわけではないので、書きかけの日報は残す。
    func sessionExpired() {
        signInError = AuthError.signedOut.errorDescription
        Task { await leave() }
    }

    private var tenantKey: String { isDemo ? "FieldExec.demoTenant" : "FieldExec.selectedTenant" }

    private var savedTenant: Tenant? {
        get {
            defaults.data(forKey: tenantKey).flatMap { try? JSONDecoder().decode(Tenant.self, from: $0) }
        }
        set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: tenantKey)
            } else {
                defaults.removeObject(forKey: tenantKey)
            }
        }
    }
}
