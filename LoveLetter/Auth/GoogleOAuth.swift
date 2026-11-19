import AppKit
import Foundation

struct OAuthTokens: Codable, Sendable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    /// What Google granted (space-separated in its response); nil for tokens saved before this was kept.
    var scopes: [String]? = nil

    func grants(_ scope: String) -> Bool { scopes?.contains(scope) ?? false }
}

struct SignInResult: Sendable {
    let email: String
    let tokens: OAuthTokens
}

/// Google OAuth 2.0 for installed apps: authorization code + PKCE, loopback redirect.
enum GoogleOAuth {
    /// Opens the system browser, waits for consent, exchanges the code for tokens.
    /// `extraScopes` asks for more than the base scopes, on top of what's already granted (incremental consent).
    static func signIn(loginHint: String? = nil, extraScopes: [String] = []) async throws -> SignInResult {
        guard OAuthConfig.isConfigured else { throw AuthError.notConfigured }

        let server = try LoopbackServer()
        defer { server.stop() }
        let port = try await server.start()
        let redirectURI = "http://127.0.0.1:\(port)"
        let pkce = PKCE()
        let state = PKCE.randomURLSafeString(byteCount: 16)

        var components = URLComponents(url: OAuthConfig.authEndpoint, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: OAuthConfig.clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: (OAuthConfig.scopes + extraScopes).joined(separator: " ")),
            URLQueryItem(name: "include_granted_scopes", value: "true"),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent select_account"),
        ]
        if let loginHint {
            components.queryItems?.append(URLQueryItem(name: "login_hint", value: loginHint))
        }
        let authURL = components.url!
        await MainActor.run { _ = NSWorkspace.shared.open(authURL) }

        let redirect = try await server.waitForRedirect()
        let code = try authorizationCode(from: redirect, expectedState: state)

        let response = try await tokenRequest([
            "code": code,
            "client_id": OAuthConfig.clientID,
            "client_secret": OAuthConfig.clientSecret,
            "redirect_uri": redirectURI,
            "grant_type": "authorization_code",
            "code_verifier": pkce.verifier,
        ])
        guard let refreshToken = response.refresh_token else { throw AuthError.noRefreshToken }
        guard let idToken = response.id_token, let email = emailFromIDToken(idToken) else {
            throw AuthError.badResponse("No email in ID token")
        }
        let tokens = OAuthTokens(
            accessToken: response.access_token,
            refreshToken: refreshToken,
            expiresAt: Date().addingTimeInterval(TimeInterval(response.expires_in)),
            scopes: response.scope?.split(separator: " ").map(String.init)
        )
        return SignInResult(email: email.lowercased(), tokens: tokens)
    }

    /// The authorization code from the loopback redirect, after checking `state` (CSRF) and errors.
    static func authorizationCode(from redirect: URL, expectedState: String) throws -> String {
        let items = URLComponents(url: redirect, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if let error = value("error") { throw AuthError.denied(error) }
        guard let state = value("state"), state == expectedState else { throw AuthError.stateMismatch }
        guard let code = value("code"), !code.isEmpty else { throw AuthError.badResponse("No authorization code") }
        return code
    }

    /// Exchanges the refresh token for a new access token.
    static func refresh(_ tokens: OAuthTokens, email: String) async throws -> OAuthTokens {
        let response = try await tokenRequest([
            "client_id": OAuthConfig.clientID,
            "client_secret": OAuthConfig.clientSecret,
            "refresh_token": tokens.refreshToken,
            "grant_type": "refresh_token",
        ], email: email)
        return OAuthTokens(
            accessToken: response.access_token,
            refreshToken: response.refresh_token ?? tokens.refreshToken,
            expiresAt: Date().addingTimeInterval(TimeInterval(response.expires_in)),
            scopes: response.scope?.split(separator: " ").map(String.init) ?? tokens.scopes
        )
    }

    /// Best-effort token revocation when an account is removed.
    static func revoke(_ token: String) async {
        var request = URLRequest(url: OAuthConfig.revokeEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(formEncode(["token": token]).utf8)
        _ = try? await URLSession.shared.data(for: request)
    }

    // MARK: - Private

    private struct TokenResponse: Decodable {
        let access_token: String
        let expires_in: Int
        let refresh_token: String?
        let id_token: String?
        let scope: String?
    }

    private struct ErrorResponse: Decodable {
        let error: String
        let error_description: String?
    }

    private static func tokenRequest(_ params: [String: String], email: String? = nil) async throws -> TokenResponse {
        var request = URLRequest(url: OAuthConfig.tokenEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(formEncode(params).utf8)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let error = try? JSONDecoder().decode(ErrorResponse.self, from: data)
            // Refreshing: a refused grant (expired, revoked, or a Testing-mode app's 7-day limit) or a 400/401
            // means the account must sign in again. Never retried.
            if let email, Self.meansSignedOut(status: status, error: error?.error) { throw AuthError.signedOut(email) }
            throw AuthError.badResponse(error?.error_description ?? error?.error ?? "HTTP \(status)")
        }
        return try JSONDecoder().decode(TokenResponse.self, from: data)
    }

    static func meansSignedOut(status: Int, error: String?) -> Bool {
        error == "invalid_grant" || status == 400 || status == 401
    }

    static func formEncode(_ params: [String: String]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return params
            .map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }
            .joined(separator: "&")
    }

    static func emailFromIDToken(_ token: String) -> String? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2,
              let data = Data(base64URLEncoded: String(parts[1])),
              let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return claims["email"] as? String
    }
}
