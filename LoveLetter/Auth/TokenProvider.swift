import Foundation

/// Hands out valid access tokens per account, refreshing (once, coalesced) when they expire.
actor TokenProvider {
    static let shared = TokenProvider()

    typealias Refresher = @Sendable (OAuthTokens, String) async throws -> OAuthTokens

    private var cache: [String: OAuthTokens] = [:]
    private var inFlight: [String: Task<OAuthTokens, Error>] = [:]
    /// Accounts whose sign-in Google no longer accepts: no more refresh attempts until they sign in again.
    private var signedOut: Set<String> = []
    private let refresher: Refresher
    /// Tests run without the Keychain (memory only).
    private let usesKeychain: Bool

    init(refresher: @escaping Refresher = { try await GoogleOAuth.refresh($0, email: $1) }, usesKeychain: Bool = true) {
        self.refresher = refresher
        self.usesKeychain = usesKeychain
    }

    func store(_ tokens: OAuthTokens, for email: String) throws {
        if usesKeychain { try KeychainStore.save(tokens, for: email) }
        cache[email] = tokens
        signedOut.remove(email)
    }

    func isSignedOut(_ email: String) -> Bool { signedOut.contains(email) }

    /// Whether the saved sign-in for this account includes a scope.
    func grants(_ scope: String, for email: String) -> Bool {
        let tokens = cache[email] ?? (usesKeychain ? KeychainStore.load(for: email) : nil)
        return tokens?.grants(scope) ?? false
    }

    func remove(_ email: String) async {
        let tokens = cache[email] ?? KeychainStore.load(for: email)
        KeychainStore.delete(for: email)
        cache[email] = nil
        signedOut.remove(email)
        if let tokens { await GoogleOAuth.revoke(tokens.refreshToken) }
    }

    func accessToken(for email: String, forceRefresh: Bool = false) async throws -> String {
        // Already known to be signed out: fail at once, without asking Google again.
        if signedOut.contains(email) { throw AuthError.signedOut(email) }
        guard let current = cache[email] ?? (usesKeychain ? KeychainStore.load(for: email) : nil) else {
            throw AuthError.signedOut(email)
        }
        cache[email] = current
        if !forceRefresh, current.expiresAt > Date().addingTimeInterval(60) {
            return current.accessToken
        }
        if let task = inFlight[email] {
            return try await task.value.accessToken
        }
        let refresher = refresher
        let task = Task { try await refresher(current, email) }
        inFlight[email] = task
        defer { inFlight[email] = nil }

        let fresh: OAuthTokens
        do {
            fresh = try await task.value
        } catch AuthError.signedOut {
            signedOut.insert(email)
            throw AuthError.signedOut(email)
        }
        if usesKeychain { try KeychainStore.save(fresh, for: email) }
        cache[email] = fresh
        return fresh.accessToken
    }
}
