import Foundation
import Observation

/// アプリ全体の状態：だれでサインインしているか、どの会社を見ているか。
/// サインインは何人分でも持てて、いま使うアカウントを 1 つ選ぶ。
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
    /// この端末に残っているアカウント（見本のときは空）。
    private(set) var accounts: [Account] = []
    /// いま使っているアカウント。
    private(set) var accountId: String?
    private(set) var signingIn = false
    var signInError: String?
    /// 通知から開いた日次PL。MainView がレポートのタブに切り替え、ReportsView が開いたら空にする。
    var reportRequest: PushRoute?
    /// 会社を選ぶ画面で、着いたら自動で開く会社（デモの会社）。
    private var pendingTenantSlug: String?

    private let sessionStore: SessionStore
    private let demoSignIn: (any DemoSigningIn)?
    private let demoHTTP = DemoFieldHTTP()
    private let webSignIn = WebSignIn()
    private let defaults: UserDefaults

    init(
        config: AppConfig,
        demo: Bool = false,
        defaults: UserDefaults = .standard,
        vault: TokenVault = KeychainStore(),
        demoSignIn: (any DemoSigningIn)? = nil
    ) {
        self.config = config
        self.isDemo = demo
        self.defaults = defaults
        let demoSignIn = demoSignIn ?? config.apiBaseURL.map { PublicDemoClient(baseURL: $0) }
        self.demoSignIn = demoSignIn
        self.sessionStore = SessionStore(config: config, vault: vault, demo: demoSignIn)
    }

    var email: String? {
        if isDemo { return "demo@example.com" }
        return account?.email
    }

    var account: Account? { accounts.first { $0.id == accountId } }

    /// API への出入り口。見本のときは決まった JSON を返すものを使う。
    var http: FieldHTTP {
        guard !isDemo, let baseURL = config.apiBaseURL, let accountId else { return demoHTTP }
        return LiveFieldHTTP(baseURL: baseURL, sessionStore: sessionStore, accountId: accountId)
    }

    /// 会社の一覧を読みに行く先。見本のときは見本の会社だけ。
    var tenantListSources: [TenantListSource] {
        isDemo
            ? [TenantListSource(environment: .production, headers: DemoFieldHTTP.headers)]
            : config.tenantListSources
    }

    func headers(for tenant: Tenant) -> TenantHeaders {
        tenant.headers(defaultPlatformId: isDemo ? DemoFieldHTTP.headers.platformId : config.platformId)
    }

    func bootstrap(reportFiles: ReportFiles = .shared) async {
        guard phase == .starting else { return }
        // プレビューのまま終了したときは、画面を閉じる処理が呼ばれない。
        reportFiles.clear()
        if isDemo {
            phase = savedTenant.map(Phase.ready) ?? .choosingTenant
            return
        }
        guard config.isComplete else {
            phase = .needsConfig
            return
        }
        accounts = await sessionStore.accounts
        let saved = defaults.string(forKey: Self.activeAccountKey)
        guard let id = accounts.first(where: { $0.id == saved })?.id ?? accounts.first?.id else {
            phase = .signedOut
            return
        }
        migrateLegacyTenant(to: id)
        activate(id)
    }

    /// サインインする。adding が true のときは、いまのアカウントを残したまま、別の人で入る。
    func signIn(adding: Bool = false) async {
        guard !signingIn else { return }
        signingIn = true
        signInError = nil
        defer { signingIn = false }
        do {
            // ほかのアカウントが残っているときは、ブラウザに残ったサインインを使わない。
            let fresh = adding || !accounts.isEmpty
            let tokens = try await webSignIn.signIn(config: config, fresh: fresh)
            try await didSignIn(tokens)
        } catch AuthError.cancelled {
            // やめただけなので、何も出さない。
        } catch {
            signInError = (error as? LocalizedError)?.errorDescription ?? AuthError.network.errorDescription
        }
    }

    /// 登録なしで、デモの会社（ひだまりダイニング）の数字を見る。
    /// デモのアカウントは本物の API を、デモの会社の中だけ読める。
    func signInWithPublicDemo() async {
        guard !signingIn, let demoSignIn, config.isComplete else { return }
        signingIn = true
        signInError = nil
        defer { signingIn = false }
        do {
            let tokens = try await demoSignIn.signIn()
            try await didSignIn(tokens)
            // 前に開いた会社をそのまま開いたときは、何もしない。会社を選ぶ画面に来たら、デモの会社を開く。
            if phase == .choosingTenant { pendingTenantSlug = PublicDemoClient.tenantSlug }
        } catch {
            signInError = (error as? LocalizedError)?.errorDescription ?? AuthError.network.errorDescription
        }
    }

    /// 会社を選ぶ画面が一覧を読んだあとに呼ぶ。デモなら、デモの会社をそのまま開く。
    func openPendingTenant(from tenants: [Tenant]) {
        guard let slug = pendingTenantSlug else { return }
        pendingTenantSlug = nil
        if let tenant = tenants.first(where: { $0.slug == slug }) { choose(tenant) }
    }

    /// 通知を押したとき。いまのアカウントでその会社に入れればそのまま、だめならほかのアカウントで開く。
    func open(_ route: PushRoute) async {
        guard !isDemo, let baseURL = config.apiBaseURL else { return }
        let order = [accountId].compactMap { $0 } + accounts.map(\.id).filter { $0 != accountId }
        for id in order {
            let http = LiveFieldHTTP(baseURL: baseURL, sessionStore: sessionStore, accountId: id)
            guard let tenants = try? await FieldAPI(http: http).listTenants(from: config.tenantListSources),
                  let tenant = tenants.first(where: { $0.id == route.tenantId })
            else { continue }
            reportRequest = route.businessDate == nil ? nil : route
            if id != accountId {
                ReportFiles.shared.clear()
                accountId = id
                defaults.set(id, forKey: Self.activeAccountKey)
            }
            choose(tenant)
            return
        }
    }

    /// 受け取ったトークンを置いて、そのアカウントに切り替える。
    func didSignIn(_ tokens: TokenSet) async throws {
        let id = try await sessionStore.store(tokens)
        accounts = await sessionStore.accounts
        if isDemo { isDemo = false }
        activate(id)
    }

    /// 残っている別のアカウントに切り替える。サインインし直さなくてよい。
    func switchAccount(to id: String) {
        guard id != accountId, accounts.contains(where: { $0.id == id }) else { return }
        ReportFiles.shared.clear()
        signInError = nil
        activate(id)
    }

    /// 設定がなくても、見本の数字で画面を見られるようにする。
    func startDemo() {
        isDemo = true
        phase = .choosingTenant
    }

    func choose(_ tenant: Tenant) {
        savedTenant = tenant
        phase = .ready(tenant)
    }

    func switchTenant() {
        ReportFiles.shared.clear()
        pendingTenantSlug = nil
        phase = .choosingTenant
    }

    /// いまのアカウントだけサインアウトする。ほかにアカウントが残っていれば、そちらに切り替える。
    func signOut() async {
        ReportFiles.shared.clear()
        if let dashboardKey { defaults.removeObject(forKey: dashboardKey) }
        if isDemo {
            if let email { ReportDraftStore.clear(user: email, in: defaults) }
            savedTenant = nil
            isDemo = false
            if !config.isComplete {
                phase = .needsConfig
            } else if let accountId {
                activate(accountId)
            } else {
                phase = .signedOut
            }
            return
        }
        guard let id = accountId else {
            phase = .signedOut
            return
        }
        if let email { ReportDraftStore.clear(user: email, in: defaults) }
        savedTenant = nil
        await PushCenter.shared.signOut(accountId: id, http: http)
        await sessionStore.signOut(id)
        await afterRemoving(id)
    }

    /// サインインが切れた（更新もできなかった）。自分で出たわけではないので、書きかけの日報は残す。
    /// ほかのアカウントには切り替えず、サインインの画面で「もう一度」か「別のアカウント」を選んでもらう。
    func sessionExpired() {
        signInError = AuthError.signedOut.errorDescription
        guard !isDemo, let id = accountId else {
            Task { await signOut() }
            return
        }
        Task {
            await sessionStore.forget(id)
            accounts = await sessionStore.accounts
            accountId = nil
            ReportFiles.shared.clear()
            phase = .signedOut
        }
    }

    private func afterRemoving(_ id: String) async {
        accounts = await sessionStore.accounts
        if let next = accounts.first {
            activate(next.id)
        } else {
            accountId = nil
            defaults.removeObject(forKey: Self.activeAccountKey)
            phase = .signedOut
        }
    }

    private func activate(_ id: String) {
        // 自分でアカウントや会社を替えたときは、デモの会社に勝手に戻さない。
        pendingTenantSlug = nil
        accountId = id
        defaults.set(id, forKey: Self.activeAccountKey)
        phase = savedTenant.map(Phase.ready) ?? .choosingTenant
    }

    // MARK: 端末に残す値

    static let activeAccountKey = "FieldExec.activeAccount"
    private static let legacyTenantKey = "FieldExec.selectedTenant"

    /// 選んだ会社は、アカウントごとに覚える。
    private var tenantKey: String? {
        if isDemo { return "FieldExec.demoTenant" }
        return accountId.map { "\(Self.legacyTenantKey).\($0)" }
    }

    /// 前回開いた配置の ID だけを残す。共有が外れていれば DashboardModel が別の配置を選ぶ。
    private var dashboardKey: String? { tenantKey.map { $0 + ".dashboards" } }

    private func dashboardScope(_ tenant: Tenant) -> String {
        let scope = headers(for: tenant)
        return "\(scope.platformId):\(scope.operatorId)"
    }

    func lastDashboard(for tenant: Tenant) -> String? {
        guard let dashboardKey else { return nil }
        return defaults.dictionary(forKey: dashboardKey)?[dashboardScope(tenant)] as? String
    }

    func rememberDashboard(_ id: String, for tenant: Tenant) {
        guard let dashboardKey, phase == .ready(tenant) else { return }
        var ids = defaults.dictionary(forKey: dashboardKey) as? [String: String] ?? [:]
        ids[dashboardScope(tenant)] = id
        defaults.set(ids, forKey: dashboardKey)
    }

    private var savedTenant: Tenant? {
        get {
            tenantKey.flatMap { defaults.data(forKey: $0) }
                .flatMap { try? JSONDecoder().decode(Tenant.self, from: $0) }
        }
        set {
            guard let tenantKey else { return }
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: tenantKey)
            } else {
                defaults.removeObject(forKey: tenantKey)
            }
        }
    }

    /// 1 アカウントだけのころに覚えていた会社を、そのアカウントのものにする。
    private func migrateLegacyTenant(to id: String) {
        guard let data = defaults.data(forKey: Self.legacyTenantKey) else { return }
        let key = "\(Self.legacyTenantKey).\(id)"
        if defaults.data(forKey: key) == nil { defaults.set(data, forKey: key) }
        defaults.removeObject(forKey: Self.legacyTenantKey)
    }
}
