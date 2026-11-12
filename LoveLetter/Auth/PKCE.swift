import CryptoKit
import Foundation
import Security

/// RFC 7636 code verifier + S256 challenge.
struct PKCE {
    let verifier: String
    let challenge: String

    init() {
        verifier = PKCE.randomURLSafeString(byteCount: 32)
        challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URLEncodedString()
    }

    static func randomURLSafeString(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        return Data(bytes).base64URLEncodedString()
    }
}
