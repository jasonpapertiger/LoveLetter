#!/bin/bash
# Renders the current screenshot set (side by side and list layouts, light and dark) into build/screens,
# replacing the previous set. Leaves the user's Layout setting as it was.
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/Build/Products/Debug/LoveLetter.app/Contents/MacOS/LoveLetter"
TMP="$HOME/Library/Containers/com.papertiger.loveletter/Data/tmp"
PREFS="$HOME/Library/Containers/com.papertiger.loveletter/Data/Library/Preferences/com.papertiger.loveletter.plist"
[ -x "$APP" ] || { echo "Build the app first (xcodebuild … -derivedDataPath build build)"; exit 1; }

layout="$(defaults read "$PREFS" Layout 2>/dev/null || echo sideBySide)"
find "$TMP" -maxdepth 1 -name "*.png" -delete 2>/dev/null || true
"$APP" -RenderScreens YES -Layout sideBySide >/dev/null 2>&1 &
pid=$!
for _ in $(seq 1 120); do sleep 2; [ -f "$TMP/html-demo-23-dark.png" ] && break; done
sleep 2
kill "$pid" 2>/dev/null || true
defaults write "$PREFS" Layout "$layout"

mkdir -p "$ROOT/build/screens"
find "$ROOT/build/screens" -maxdepth 1 -name "*.png" ! -name "app-icon.png" -delete
find "$TMP" -maxdepth 1 -name "*.png" ! -name "*-4x.png" ! -name "*-web[0-9]*" -exec cp {} "$ROOT/build/screens/" \;
find "$TMP" -maxdepth 1 -name "*.png" -delete
echo "render-screens: $(ls "$ROOT/build/screens" | wc -l | tr -d ' ') screenshots in build/screens"
