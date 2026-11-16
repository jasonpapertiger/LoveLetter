import Foundation
import Security

/// Stores OAuth tokens per account as generic passwords in the login Keychain.
enum KeychainStore {
    private static let service = "com.papertiger.loveletter.oauth"

    static func save(_ tokens: OAuthTokens, for account: String) throws {
        let data = try JSONEncoder().encode(tokens)
        let query = baseQuery(account)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw KeychainError(status: addStatus) }
        } else if status != errSecSuccess {
            throw KeychainError(status: status)
        }
    }

    static func load(for account: String) -> OAuthTokens? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data
        else { return nil }
        guard let tokens = try? JSONDecoder().decode(OAuthTokens.self, from: data) else { return nil }
        reownIfNeeded(tokens, for: account)
        return tokens
    }

    /// Items saved by an earlier, ad-hoc-signed build trust only that build, so macOS asked for the keychain on
    /// every rebuild. Once the app has a stable signature, re-create each item once so it trusts this app from now on.
    private static func reownIfNeeded(_ tokens: OAuthTokens, for account: String) {
        let key = "KeychainOwned-" + account
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        SecItemDelete(baseQuery(account) as CFDictionary)
        if (try? save(tokens, for: account)) != nil { UserDefaults.standard.set(true, forKey: key) }
    }

    static func delete(for account: String) {
        SecItemDelete(baseQuery(account) as CFDictionary)
    }

    private static func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }
}

struct KeychainError: LocalizedError {
    let status: OSStatus
    var errorDescription: String? {
        (SecCopyErrorMessageString(status, nil) as String?) ?? "Keychain error \(status)"
    }
}
