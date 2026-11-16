import Foundation

/// Google OAuth settings. Client ID/secret come from Config/Secrets.xcconfig via Info.plist.
enum OAuthConfig {
    static let authEndpoint = URL(string: "https://accounts.google.com/o/oauth2/v2/auth")!
    static let tokenEndpoint = URL(string: "https://oauth2.googleapis.com/token")!
    static let revokeEndpoint = URL(string: "https://oauth2.googleapis.com/revoke")!

    static let scopes = [
        "openid",
        "email",
        "https://www.googleapis.com/auth/gmail.modify",
    ]
    /// Only asked for when you first delete something for good (Empty Trash, Delete forever): Gmail's permanent
    /// delete needs full mail access.
    static let fullMailScope = "https://mail.google.com/"
    /// Filters (Mark Spam and block), asked for the first time it's used.
    static let settingsScope = "https://www.googleapis.com/auth/gmail.settings.basic"

    static var clientID: String { infoValue("GoogleClientID") }
    static var clientSecret: String { infoValue("GoogleClientSecret") }
    static var isConfigured: Bool { !clientID.isEmpty && !clientSecret.isEmpty }

    private static func infoValue(_ key: String) -> String {
        let value = (Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "")
            .trimmingCharacters(in: .whitespaces)
        return value.hasPrefix("$(") ? "" : value
    }
}
