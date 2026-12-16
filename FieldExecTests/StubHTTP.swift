import Foundation
@testable import FieldExec

/// 決まった JSON を返し、読まれた所を覚えておく API。
final class StubHTTP: FieldHTTP, @unchecked Sendable {
    private let lock = NSLock()
    private var _bodies: [String: String] = [:]
    private var _failures: [String: FieldAPIError] = [:]
    private var _requests: [FieldRequest] = []

    var bodies: [String: String] {
        get { lock.withLock { _bodies } }
        set { lock.withLock { _bodies = newValue } }
    }
    var failures: [String: FieldAPIError] {
        get { lock.withLock { _failures } }
        set { lock.withLock { _failures = newValue } }
    }
    var requests: [FieldRequest] { lock.withLock { _requests } }

    func send(_ request: FieldRequest) async throws -> Data {
        try lock.withLock {
            _requests.append(request)
            if let failure = _failures[request.path] { throw failure }
            guard let body = _bodies[request.path] else { throw FieldAPIError.http(404) }
            return Data(body.utf8)
        }
    }
}
