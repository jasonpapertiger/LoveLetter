#!/bin/bash
# Quits every running LoveLetter (any copy) and opens the one just built, so only the newest ever runs.
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/Build/Products/Debug/LoveLetter.app"
pkill -x LoveLetter 2>/dev/null
for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x LoveLetter >/dev/null || break; sleep 0.3; done
pkill -9 -x LoveLetter 2>/dev/null
touch "$APP"
open "$APP"
