import CryptoKit
import Foundation
import Security

/// RFC 7636 code verifier + S256 challenge.
struct PKCE {
    let verifier: String
    let challenge: String

    init(verifier: String = PKCE.randomURLSafeString(byteCount: 32)) {
        self.verifier = verifier
        challenge = PKCE.challenge(for: verifier)
    }

    /// S256: base64url(SHA-256(verifier)), no padding.
    static func challenge(for verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncodedString()
    }

    static func randomURLSafeString(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        return Data(bytes).base64URLEncodedString()
    }
}
