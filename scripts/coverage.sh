#!/bin/bash
# Runs the tests with code coverage and redraws the coverage map in Benchmarks/report.html (which views and which
# sync paths the tests run). The coverage build lives in build/DerivedData-coverage and is deleted afterwards.
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DD="$ROOT/build/DerivedData-coverage"
TMP="$(mktemp -d)"
trap 'rm -rf "$DD" "$TMP"' EXIT
mkdir -p "$ROOT/Benchmarks" "$DD"
# The scheme cleans builds after every test run; this one is still needed until the report is read.
touch "$DD/.in-use"

# The sandbox stops the test host writing its coverage counts, so this build alone runs unsandboxed (tests use an
# in-memory store and never touch your mail or settings).
sed '/com.apple.security.app-sandbox/{n;s/<true\/>/<false\/>/;}' "$ROOT/Config/LoveLetter.entitlements" > "$TMP/coverage.entitlements"

echo "coverage: running the tests with coverage…"
xcodebuild test -project "$ROOT/LoveLetter.xcodeproj" -scheme LoveLetter -destination "platform=macOS,arch=$(uname -m)" \
    -derivedDataPath "$DD" -enableCodeCoverage YES -resultBundlePath "$TMP/tests.xcresult" -quiet \
    CODE_SIGN_ENTITLEMENTS="$TMP/coverage.entitlements" \
    || echo "coverage: some tests failed (coverage still counts what ran)"
xcrun xccov view --report --json "$TMP/tests.xcresult" > "$TMP/coverage.json"
python3 "$ROOT/scripts/bench_report.py" coverage "$TMP/coverage.json" "$ROOT/Benchmarks"
python3 "$ROOT/scripts/bench_report.py" report "$ROOT/Benchmarks"
"$ROOT/scripts/clean-builds.sh" >/dev/null 2>&1 || true
echo "coverage: open $ROOT/Benchmarks/report.html"
