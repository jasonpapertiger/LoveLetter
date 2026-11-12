import Foundation

enum AuthError: LocalizedError {
    case notConfigured
    case stateMismatch
    case denied(String)
    case badResponse(String)
    case noRefreshToken
    case signedOut(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: "Add your Google client ID and secret to Config/Secrets.xcconfig, then rebuild."
        case .stateMismatch: "Sign-in response didn't match the request. Try again."
        case .denied(let reason): "Sign-in was cancelled or denied (\(reason))."
        case .badResponse(let message): "Google sign-in failed: \(message)"
        case .noRefreshToken: "Google didn't return a refresh token. Remove the app's access at myaccount.google.com/permissions and sign in again."
        case .signedOut(let email): "\(email) needs to sign in again."
        }
    }
}
