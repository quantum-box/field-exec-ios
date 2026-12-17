import Foundation
import Security

/// アカウントごとのトークンの置き場。テストでは手元のメモリに置くものに差し替える。
protocol TokenVault: Sendable {
    /// 置いてあるトークンを全部読む。キーは置いたときの名前。
    func loadAll() -> [String: TokenSet]
    func save(_ tokens: TokenSet, as name: String)
    func delete(_ name: String)
}

/// トークンを Keychain に置く。この端末だけで、初回のロック解除後に読める。
/// アカウントごとに 1 件ずつ、アカウントの ID を名前にして置く。
struct KeychainStore: TokenVault {
    var service = "FieldExec.session"

    func loadAll() -> [String: TokenSet] {
        var query = serviceQuery
        query[kSecReturnData as String] = true
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var items: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &items) == errSecSuccess,
              let rows = items as? [[String: Any]]
        else { return [:] }
        var result: [String: TokenSet] = [:]
        for row in rows {
            guard let name = row[kSecAttrAccount as String] as? String,
                  let data = row[kSecValueData as String] as? Data,
                  let tokens = try? JSONDecoder().decode(TokenSet.self, from: data)
            else { continue }
            result[name] = tokens
        }
        return result
    }

    func save(_ tokens: TokenSet, as name: String) {
        guard let data = try? JSONEncoder().encode(tokens) else { return }
        let update: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemUpdate(query(name) as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = query(name)
            add.merge(update) { _, new in new }
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    func delete(_ name: String) {
        SecItemDelete(query(name) as CFDictionary)
    }

    private var serviceQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
    }

    private func query(_ name: String) -> [String: Any] {
        var query = serviceQuery
        query[kSecAttrAccount as String] = name
        return query
    }
}

/// メモリだけに置く。テストと、Keychain を使えない所で使う。
final class MemoryVault: TokenVault, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: TokenSet]

    init(_ items: [String: TokenSet] = [:]) { self.items = items }

    func loadAll() -> [String: TokenSet] { lock.withLock { items } }
    func save(_ tokens: TokenSet, as name: String) { lock.withLock { items[name] = tokens } }
    func delete(_ name: String) { _ = lock.withLock { items.removeValue(forKey: name) } }
}
