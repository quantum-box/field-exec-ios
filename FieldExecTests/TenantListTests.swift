import Foundation
import Testing
@testable import FieldExec

/// 会社の一覧は、Web 版と同じく本番と検証環境の両方から集める。
struct TenantListTests {
    private let production = TenantListSource(
        environment: .production, headers: TenantHeaders(operatorId: "op-prod", platformId: "pf-prod")
    )
    private let sandbox = TenantListSource(
        environment: .sandbox, headers: TenantHeaders(operatorId: "op-sb", platformId: "pf-sb")
    )

    @Test func 本番と検証環境の会社を合わせて出し検証環境の会社には検証環境の値を付ける() async throws {
        let http = ByOperatorHTTP(bodies: [
            "op-prod": #"[{"id":"t-prod","name":"本番の会社"}]"#,
            "op-sb": #"[{"id":"t-sb","name":"検証の会社"}]"#,
        ])
        let tenants = try await FieldAPI(http: http).listTenants(from: [production, sandbox])

        #expect(tenants.map(\.id) == ["t-prod", "t-sb"])
        #expect(tenants[1].isSandbox)
        #expect(tenants[1].headers(defaultPlatformId: "pf-prod") == TenantHeaders(operatorId: "t-sb", platformId: "pf-sb"))
        #expect(!tenants[0].isSandbox)
    }

    @Test func 本番に会社がなくても検証環境の会社は出る() async throws {
        let http = ByOperatorHTTP(bodies: [
            "op-prod": "[]",
            "op-sb": #"[{"id":"t-sb","name":"検証の会社"}]"#,
        ])
        let tenants = try await FieldAPI(http: http).listTenants(from: [production, sandbox])
        #expect(tenants.map(\.id) == ["t-sb"])
    }

    @Test func 片方だけ読めなければ読めた方を出す() async throws {
        let http = ByOperatorHTTP(
            bodies: ["op-prod": #"[{"id":"t-prod","name":"本番の会社"}]"#],
            failures: ["op-sb": .http(500)]
        )
        let tenants = try await FieldAPI(http: http).listTenants(from: [production, sandbox])
        #expect(tenants.map(\.id) == ["t-prod"])
    }

    @Test func どちらも読めなければ失敗にする() async {
        let http = ByOperatorHTTP(bodies: [:], failures: ["op-prod": .network, "op-sb": .network])
        await #expect(throws: FieldAPIError.network) {
            try await FieldAPI(http: http).listTenants(from: [production, sandbox])
        }
    }

    @Test func サインインが切れていたら読めた方があっても入り直してもらう() async {
        let http = ByOperatorHTTP(
            bodies: ["op-prod": #"[{"id":"t-prod","name":"本番の会社"}]"#],
            failures: ["op-sb": .unauthorized]
        )
        await #expect(throws: FieldAPIError.unauthorized) {
            try await FieldAPI(http: http).listTenants(from: [production, sandbox])
        }
    }

    @Test func 検証環境の値がなければ本番だけを読む() {
        var config = AppConfig.empty
        config.listOperatorId = "op-prod"
        config.platformId = "pf-prod"
        #expect(config.tenantListSources == [production])
        config.sandboxListOperatorId = "op-sb"
        config.sandboxPlatformId = "pf-sb"
        #expect(config.tenantListSources == [production, sandbox])
    }

    @Test func 前の版で覚えた会社も読める() throws {
        let old = #"{"id":"t","name":"会社"}"#
        let tenant = try JSONDecoder().decode(Tenant.self, from: Data(old.utf8))
        #expect(tenant.environment == nil)
        #expect(!tenant.isSandbox)
    }
}

/// 一覧を読みに行く先（x-operator-id）ごとに、決まった応答を返す。
private struct ByOperatorHTTP: FieldHTTP {
    var bodies: [String: String]
    var failures: [String: FieldAPIError] = [:]

    func send(_ request: FieldRequest) async throws -> Data {
        if let failure = failures[request.tenant.operatorId] { throw failure }
        guard let body = bodies[request.tenant.operatorId] else { throw FieldAPIError.http(404) }
        return Data(body.utf8)
    }
}
