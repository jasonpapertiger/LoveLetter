import Foundation

/// Hands out valid access tokens per account, refreshing (once, coalesced) when they expire.
actor TokenProvider {
    static let shared = TokenProvider()

    private var cache: [String: OAuthTokens] = [:]
    private var inFlight: [String: Task<OAuthTokens, Error>] = [:]

    func store(_ tokens: OAuthTokens, for email: String) throws {
        try KeychainStore.save(tokens, for: email)
        cache[email] = tokens
    }

    func remove(_ email: String) async {
        let tokens = cache[email] ?? KeychainStore.load(for: email)
        KeychainStore.delete(for: email)
        cache[email] = nil
        if let tokens { await GoogleOAuth.revoke(tokens.refreshToken) }
    }

    func hasTokens(for email: String) -> Bool {
        cache[email] != nil || KeychainStore.load(for: email) != nil
    }

    func accessToken(for email: String, forceRefresh: Bool = false) async throws -> String {
        guard let current = cache[email] ?? KeychainStore.load(for: email) else {
            throw AuthError.signedOut(email)
        }
        cache[email] = current
        if !forceRefresh, current.expiresAt > Date().addingTimeInterval(60) {
            return current.accessToken
        }
        if let task = inFlight[email] {
            return try await task.value.accessToken
        }
        let task = Task { try await GoogleOAuth.refresh(current, email: email) }
        inFlight[email] = task
        defer { inFlight[email] = nil }

        let fresh = try await task.value
        try KeychainStore.save(fresh, for: email)
        cache[email] = fresh
        return fresh.accessToken
    }
}
