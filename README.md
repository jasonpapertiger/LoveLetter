# LoveLetter

Native macOS Gmail client (SwiftUI, macOS 14+). Personal use.

## Setup
1. Create a Desktop OAuth client in Google Cloud (Gmail API enabled, External consent screen in Testing, your accounts as test users).
2. `cp Config/Secrets.example.xcconfig Config/Secrets.xcconfig` and fill in the client ID and secret.
3. Open `LoveLetter.xcodeproj`, pick your team under Signing (optional, avoids Keychain prompts after rebuilds), and Run.

## Layout
- `LoveLetter/Auth` – OAuth 2.0 + PKCE (loopback redirect), Keychain, token refresh
- `LoveLetter/GmailService` – Gmail REST client and API models
- `LoveLetter/Sync` – SwiftData cache models and sync engine
- `LoveLetter/App` – app entry and `AppModel` (state + intents the UI calls)
- `LoveLetter/UI` – plain SwiftUI views, no styling

## Builds and screenshots

- Build and test into `build/` (`xcodebuild -project LoveLetter.xcodeproj -scheme LoveLetter -derivedDataPath build test`).
  Diagnostic builds (sanitizers, perf, strict) go in `build/DerivedData-<kind>` and are deleted when done.
- `scripts/clean-builds.sh` removes old and diagnostic builds, extra test results, stale Xcode DerivedData for
  LoveLetter, screenshot leftovers, and forgotten copies of the app. It runs automatically after every test run
  (scheme post-action).
- `scripts/render-screens.sh` replaces `build/screens` with one current screenshot set (both layouts, light and dark).
