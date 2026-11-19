import SwiftData
import XCTest
@testable import LoveLetter

final class PaletteAuthTests: XCTestCase {
    func testWarmthIsClamped() {
        for dark in [false, true] {
            XCTAssertEqual(Palette.outlineHex(darkMode: dark, warmth: -10), Palette.outlineHex(darkMode: dark, warmth: 0))
            XCTAssertEqual(Palette.outlineHex(darkMode: dark, warmth: 100), Palette.outlineHex(darkMode: dark, warmth: 24))
            XCTAssertEqual(Palette.surfaceHexes(darkMode: dark, warmth: .nan).card.count, 7)
        }
    }

    func testWarmthMovesTowardAmber() {
        func rgb(_ hex: String) -> (Int, Int, Int) {
            let v = Int(hex.dropFirst(), radix: 16)!
            return (v >> 16, (v >> 8) & 0xFF, v & 0xFF)
        }
        let cool = rgb(Palette.outlineHex(darkMode: false, warmth: 0)), warm = rgb(Palette.outlineHex(darkMode: false, warmth: 24))
        XCTAssertGreaterThan(cool.2 - warm.2, cool.0 - warm.0, "warmer = blue drops faster than red")
        let light = Palette.surfaceHexes(darkMode: false, warmth: 8)
        XCTAssertNotEqual(light.card, light.selected)
        XCTAssertEqual(Palette.make(darkMode: true, warmth: 0).colorScheme, .dark)
        XCTAssertEqual(Palette.make(darkMode: false, warmth: 24).colorScheme, .light)
    }

    @MainActor func testReaderSettingsClampAndPersist() {
        let defaults = UserDefaults(suiteName: "LoveLetterTests-\(UUID().uuidString)")!
        let settings = ReaderSettings(defaults: defaults)
        XCTAssertEqual(settings.bodySize, 17)
        settings.setBodySize(100); XCTAssertEqual(settings.bodySize, 26)
        settings.setBodySize(1); XCTAssertEqual(settings.bodySize, 14)
        settings.setWarmth(30); XCTAssertEqual(settings.warmth, 24)
        settings.setWarmth(.nan); XCTAssertEqual(settings.warmth, 0)
        settings.setWarmth(24)
        settings.darkMode = true
        let reloaded = ReaderSettings(defaults: defaults)
        XCTAssertEqual(reloaded.bodySize, 14); XCTAssertEqual(reloaded.warmth, 24); XCTAssertTrue(reloaded.darkMode)
    }

    // MARK: PKCE and OAuth redirect

    func testPKCEMatchesRFC7636Vector() {
        XCTAssertEqual(PKCE.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"), "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        let pkce = PKCE()
        XCTAssertEqual(pkce.verifier.count, 43)
        XCTAssertTrue(pkce.verifier.allSatisfy { $0.isLetter || $0.isNumber || "-_".contains($0) })
        XCTAssertNotEqual(PKCE().verifier, pkce.verifier)
    }

    func testRedirectValidation() throws {
        let ok = URL(string: "http://127.0.0.1:5000/?state=abc&code=4%2F0Ab")!
        XCTAssertEqual(try GoogleOAuth.authorizationCode(from: ok, expectedState: "abc"), "4/0Ab")
        XCTAssertThrowsError(try GoogleOAuth.authorizationCode(from: ok, expectedState: "xyz"))
        XCTAssertThrowsError(try GoogleOAuth.authorizationCode(from: URL(string: "http://127.0.0.1/?code=1")!, expectedState: "abc"),
                             "a missing state is a mismatch")
        XCTAssertThrowsError(try GoogleOAuth.authorizationCode(from: URL(string: "http://127.0.0.1/?error=access_denied&state=abc")!,
                                                               expectedState: "abc"))
        XCTAssertThrowsError(try GoogleOAuth.authorizationCode(from: URL(string: "http://127.0.0.1/?state=abc&code=")!, expectedState: "abc"))
    }

    func testEmailFromIDToken() {
        let payload = Data(#"{"email":"Me@Example.com","sub":"1"}"#.utf8).base64URLEncodedString()
        XCTAssertEqual(GoogleOAuth.emailFromIDToken("h.\(payload).s"), "Me@Example.com")
        XCTAssertNil(GoogleOAuth.emailFromIDToken("garbage"))
    }

    // MARK: Token refresh

    func testConcurrentRefreshesCoalesce() async throws {
        let calls = Counter()
        let provider = TokenProvider(refresher: { tokens, _ in
            await calls.increment()
            try await Task.sleep(for: .milliseconds(80))
            return OAuthTokens(accessToken: "fresh", refreshToken: tokens.refreshToken, expiresAt: Date().addingTimeInterval(3600))
        }, usesKeychain: false)
        try await provider.store(OAuthTokens(accessToken: "old", refreshToken: "r", expiresAt: Date().addingTimeInterval(-10)),
                                 for: "me@x.com")
        let tokens = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<10 { group.addTask { try await provider.accessToken(for: "me@x.com") } }
            return try await group.reduce(into: [String]()) { $0.append($1) }
        }
        XCTAssertEqual(Set(tokens), ["fresh"])
        let count = await calls.value
        XCTAssertEqual(count, 1, "ten concurrent requests share one refresh")
        // A valid token is returned without refreshing.
        _ = try await provider.accessToken(for: "me@x.com")
        let after = await calls.value
        XCTAssertEqual(after, 1)
    }

    func testRefreshFailurePropagatesAndRetries() async throws {
        let calls = Counter()
        let provider = TokenProvider(refresher: { _, _ in
            await calls.increment()
            throw URLError(.timedOut)
        }, usesKeychain: false)
        try await provider.store(OAuthTokens(accessToken: "old", refreshToken: "r", expiresAt: .distantPast), for: "a@x.com")
        do { _ = try await provider.accessToken(for: "a@x.com"); XCTFail("should throw") } catch {}
        do { _ = try await provider.accessToken(for: "a@x.com"); XCTFail("should throw") } catch {}
        let count = await calls.value
        XCTAssertEqual(count, 2, "a failed refresh doesn't stick; the next call tries again")
        do { _ = try await provider.accessToken(for: "nobody@x.com"); XCTFail("should throw") } catch AuthError.signedOut {} catch {
            XCTFail("unknown accounts are signed out")
        }
    }
}

extension PaletteAuthTests {
    /// The text size (and the other reading settings) come back exactly as saved after quitting and reopening.
    @MainActor
    func testReaderSettingsSurviveARelaunch() throws {
        let name = "LoveLetterTests.reader"
        let suite = try XCTUnwrap(UserDefaults(suiteName: name))
        suite.removePersistentDomain(forName: name)
        defer { suite.removePersistentDomain(forName: name) }
        let first = ReaderSettings(defaults: suite)
        first.setBodySize(19)
        first.setWarmth(12)
        for _ in 0..<3 {
            let reopened = ReaderSettings(defaults: suite)   // a relaunch: read back, nothing re-applied
            XCTAssertEqual(reopened.bodySize, 19)
            XCTAssertEqual(reopened.warmth, 12)
        }
    }

    /// Tests (and demo or stress runs) keep their settings in a scratch suite: changing the text size here never
    /// reaches the real app's settings.
    @MainActor
    func testTestsNeverTouchTheRealSettings() throws {
        XCTAssertFalse(AppDefaults.store === UserDefaults.standard)
        let before = UserDefaults.standard.object(forKey: "ReaderBodySize") as? Double
        let container = try ModelContainer(for: MailAccount.self, MailLabel.self, MailThread.self, ReplyDraft.self,
                                           configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let model = AppModel(container: container)
        defer { model.stopBackgroundWork() }
        model.increaseTextSize(); model.increaseTextSize()
        model.layout = .list
        XCTAssertEqual(UserDefaults.standard.object(forKey: "ReaderBodySize") as? Double, before)
    }

    /// Google refuses the refresh (invalid_grant, as when a Testing-mode app's 7-day sign-in runs out): the account
    /// is signed out once, and later calls fail at once without asking Google again, until it signs in again.
    func testInvalidGrantSignsOutWithoutRetrying() async throws {
        let calls = Counter()
        let provider = TokenProvider(refresher: { _, email in
            await calls.increment()
            throw AuthError.signedOut(email)
        }, usesKeychain: false)
        try await provider.store(OAuthTokens(accessToken: "old", refreshToken: "r", expiresAt: .distantPast), for: "a@x.com")
        try await provider.store(OAuthTokens(accessToken: "ok", refreshToken: "r2", expiresAt: .distantFuture), for: "b@x.com")
        for _ in 0..<5 {
            do { _ = try await provider.accessToken(for: "a@x.com"); XCTFail("should throw") } catch AuthError.signedOut {} catch {
                XCTFail("expected signedOut, got \(error)")
            }
        }
        let count = await calls.value
        XCTAssertEqual(count, 1, "no retry loop: Google is asked once")
        let signedOut = await provider.isSignedOut("a@x.com")
        XCTAssertTrue(signedOut)
        // Other accounts keep working.
        let other = try await provider.accessToken(for: "b@x.com")
        XCTAssertEqual(other, "ok")
        // Signing in again clears it.
        try await provider.store(OAuthTokens(accessToken: "new", refreshToken: "r3", expiresAt: .distantFuture), for: "a@x.com")
        let back = try await provider.accessToken(for: "a@x.com")
        XCTAssertEqual(back, "new")
    }

    func testRefreshResponsesThatMeanSignedOut() {
        XCTAssertTrue(GoogleOAuth.meansSignedOut(status: 400, error: "invalid_grant"))
        XCTAssertTrue(GoogleOAuth.meansSignedOut(status: 400, error: nil))
        XCTAssertTrue(GoogleOAuth.meansSignedOut(status: 401, error: "unauthorized_client"))
        XCTAssertFalse(GoogleOAuth.meansSignedOut(status: 500, error: nil))
        XCTAssertFalse(GoogleOAuth.meansSignedOut(status: 503, error: "backend_error"))
    }
}

actor Counter {
    private(set) var value = 0
    func increment() { value += 1 }
}
