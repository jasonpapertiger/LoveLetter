#!/bin/bash
# Benchmarks this build and adds it to the history chart (Benchmarks/report.html).
#
#   scripts/bench.sh            build Release with the perf probe, measure, record, redraw the report
#   scripts/bench.sh --report   only redraw the report (also picks up new coverage and bug data)
#   scripts/bench.sh --accept   approve the newest run by hand (a slowdown that's on purpose)
#
# Each run is checked and approved automatically when nothing got worse than the recent approved builds (or past a
# hard limit); the checks are CHECKS in scripts/bench_report.py. The script exits 1 when a run isn't approved, so it
# can gate a commit or a CI step.
#
# Measures, on a 5,000-conversation stress inbox (in memory, never your real mail):
#   launch time (process start to first frame, median of 5 launches), inbox scroll frame times,
#   email render time (text and HTML), frame times and dropped frames during the app's animations (a window shows
#   briefly while these run), and memory while scrolling the whole inbox three times (growth between passes = leak).
# Each run appends one line to Benchmarks/history.jsonl (commit, date, numbers); Benchmarks/latest.json holds the
# full frame and memory series for the newest run.
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/Benchmarks"
DD="$ROOT/build/DerivedData-perf"
mkdir -p "$OUT"

if [ "${1:-}" = "--accept" ]; then
    python3 "$ROOT/scripts/bench_report.py" accept "$OUT"
    python3 "$ROOT/scripts/bench_report.py" report "$OUT"
    exit 0
fi

if [ "${1:-}" != "--report" ]; then
    trap 'rm -rf "$DD"' EXIT
    echo "bench: building Release with the perf probe…"
    xcodebuild -project "$ROOT/LoveLetter.xcodeproj" -scheme LoveLetter -configuration Release \
        -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$DD" SWIFT_ACTIVE_COMPILATION_CONDITIONS=PERF build -quiet
    APP="$DD/Build/Products/Release/LoveLetter.app/Contents/MacOS/LoveLetter"
    TMP="$(mktemp -d)"

    run() { # run <out.json> <args…>: launches, waits up to 5 minutes for the probe to write its results and quit.
        local out="$1"; shift
        rm -f "$out"
        # The app is sandboxed, so it prints its results (one PERFJSON line) rather than writing a file.
        "$APP" "$@" -PerfProbe YES -PerfOut stdout > "$out.log" 2>/dev/null &
        local pid=$!
        for _ in $(seq 1 600); do
            kill -0 "$pid" 2>/dev/null || break
            sleep 0.5
        done
        kill "$pid" 2>/dev/null || true
        sed -n 's/^PERFJSON //p' "$out.log" > "$out"
        [ -s "$out" ] || { echo "bench: no results from $*"; return 1; }
    }

    echo "bench: launch time (5 launches)…"
    for i in 1 2 3 4 5; do run "$TMP/launch-$i.json" -StressDemo 200 -PerfOnly launch; done
    echo "bench: scrolling, rendering, animations and memory (a window shows briefly)…"
    run "$TMP/full.json" -StressDemo 5000

    python3 "$ROOT/scripts/bench_report.py" record "$TMP" "$OUT"
    rm -rf "$TMP"
fi

python3 "$ROOT/scripts/bench_report.py" report "$OUT"
[ "${1:-}" = "--report" ] || "$ROOT/scripts/clean-builds.sh" >/dev/null 2>&1 || true
echo "bench: open $OUT/report.html"
if [ "${1:-}" != "--report" ] && [ "$(cat "$OUT/.verdict" 2>/dev/null)" = "rejected" ]; then exit 1; fi
