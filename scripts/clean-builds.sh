#!/bin/bash
# Removes old and test builds so they don't pile up. Keeps the main build (build/Build and the caches next to it)
# and the current screenshot set (build/screens). Safe to run any time; runs automatically after each test run
# (scheme post-action) and should be run at the end of every build/test session.
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build"
CONTAINER="$HOME/Library/Containers/com.papertiger.loveletter/Data"
XCODE_DD="$HOME/Library/Developer/Xcode/DerivedData"

size() { du -sk "$@" 2>/dev/null | awk '{s+=$1} END {print s+0}'; }
before=$(size "$BUILD" "$XCODE_DD" "$CONTAINER/tmp")

if [ -d "$BUILD" ]; then
    # Alternate builds (sanitizers, perf, strict…) live in build/DerivedData-<kind> or older ad-hoc folders.
    keep=" Build CompilationCache.noindex Index.noindex Logs ModuleCache.noindex SDKExplicitPrecompiledModules SDKStatCaches.noindex info.plist screens "
    for entry in "$BUILD"/*; do
        [ -e "$entry" ] || continue
        name="$(basename "$entry")"
        # A build a script is still using (scripts/coverage.sh marks its own; it deletes it when done).
        [ -e "$entry/.in-use" ] && continue
        case "$keep" in *" $name "*) ;; *) rm -rf "${entry:?}" ;; esac
    done
    # Only the newest test result bundle.
    if [ -d "$BUILD/Logs/Test" ]; then
        { ls -1dt "$BUILD/Logs/Test"/*.xcresult 2>/dev/null || true; } | tail -n +2 | while read -r old; do rm -rf "${old:?}"; done
    fi
fi

# Xcode's own DerivedData for LoveLetter: keep only the most recently used one.
if [ -d "$XCODE_DD" ]; then
    { ls -1dt "$XCODE_DD"/LoveLetter-* 2>/dev/null || true; } | tail -n +2 | while read -r old; do rm -rf "${old:?}"; done
fi

# Screenshot renders left in the app's temporary folder (build/screens holds the current set).
if [ -d "$CONTAINER/tmp" ]; then
    # (macOS may refuse access to the container: then there is nothing to do here.)
    find "$CONTAINER/tmp" -maxdepth 1 -name "*.png" -delete 2>/dev/null || true
fi

# Forget deleted copies of the app so "Open With" and Spotlight only show the real one.
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
if [ -x "$LSREG" ]; then
    "$LSREG" -dump 2>/dev/null | sed -n 's/^path: *\(.*LoveLetter\.app\) (0x[0-9a-f]*)$/\1/p' | sort -u | while read -r app; do
        [ -d "$app" ] || "$LSREG" -u "$app" 2>/dev/null || true
    done
fi

after=$(size "$BUILD" "$XCODE_DD" "$CONTAINER/tmp")
echo "clean-builds: freed $(( (before - after) / 1024 )) MB (build/ is now $(du -sh "$BUILD" 2>/dev/null | cut -f1))"
