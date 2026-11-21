# LoveLetter

Native macOS Gmail client (SwiftUI, macOS 14+). Personal use.

## Setup
1. Create a Desktop OAuth client in Google Cloud (Gmail API enabled, External consent screen in Testing, your accounts as test users). For contact suggestions, also enable the People API and add the `contacts.readonly` and `contacts.other.readonly` scopes.
2. `cp Config/Secrets.example.xcconfig Config/Secrets.xcconfig` and fill in the client ID and secret.
3. Open `LoveLetter.xcodeproj`, pick your team under Signing (optional, avoids Keychain prompts after rebuilds), and Run.

## Layout
- `LoveLetter/Auth` – OAuth 2.0 + PKCE (loopback redirect), Keychain, token refresh
- `LoveLetter/GmailService` – Gmail REST client, API models, Google contacts (People API)
- `LoveLetter/Sync` – SwiftData cache models, sync engine, saved conversations, demo data
- `LoveLetter/App` – app entry, `AppModel` (state + intents the UI calls), settings store
- `LoveLetter/Shared` – sanitizing and splitting mail, plain-text reflow, Pitches, reply drafts, people
- `LoveLetter/UI` – SwiftUI views; tokens and shared components in `UI/DesignSystem` (see `DESIGN.md`)

## Builds and screenshots

- Build and test into `build/` (`xcodebuild -project LoveLetter.xcodeproj -scheme LoveLetter -derivedDataPath build test`).
  Diagnostic builds (sanitizers, perf, strict) go in `build/DerivedData-<kind>` and are deleted when done.
- `scripts/clean-builds.sh` removes old and diagnostic builds, extra test results, stale Xcode DerivedData for
  LoveLetter, screenshot leftovers, and forgotten copies of the app. It runs automatically after every test run
  (scheme post-action).
- `scripts/relaunch.sh` quits every running copy and opens the fresh build.
- `scripts/lint-design.sh` (a build step) fails the build on unnamed numbers in view code.
- `scripts/render-screens.sh` replaces `build/screens` with one current screenshot set (both layouts, light and dark).
- `scripts/bench.sh` benchmarks a Release build on a 5,000-conversation stress inbox (launch time, inbox scroll frame
  times, email render time, dropped frames during animations, memory while scrolling) and adds the run to
  `Benchmarks/history.jsonl`. `scripts/coverage.sh` runs the tests with coverage. Both redraw
  `Benchmarks/report.html`: the per-build charts, the coverage map (views and sync paths), and bugs and crashes by area.
  `scripts/bench.sh --report` only redraws it. A window shows for a few seconds while the animations are measured.
- `SyncStateGraphTests` walks every state of a conversation (read/unread × Inbox, Archive, Trash, Spam, deleted)
  through every action against a fake Gmail, online, offline and with Undo; `AppStateGraphTests` walks every
  three-step path through the app's screens.
