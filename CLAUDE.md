# LoveLetter: working notes

- Build and test with `-derivedDataPath build`. Put any diagnostic build (ASan, TSan, perf, strict…) in
  `build/DerivedData-<kind>` and delete it at the end of the run that made it.
- Run `scripts/clean-builds.sh` at the end of every build/test session (the scheme also runs it after each test
  run). It keeps the main build and `build/screens`, and removes everything else that piles up.
- Screenshots: `scripts/render-screens.sh` (it overwrites `build/screens` and leaves the user's Layout setting as
  it was). Don't add new screenshot sets beside it.
- Never touch `Config/Secrets.xcconfig`.
