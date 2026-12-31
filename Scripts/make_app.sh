#!/bin/bash
# Makes build/Kothabol.app.
#   Scripts/make_app.sh            release, for this Mac
#   Scripts/make_app.sh debug      with the hooks for tests
#   KOTHABOL_SIGN=NAME             signs with this identity instead of ad hoc
set -euo pipefail
cd "$(dirname "$0")/.."
kind="${1:-release}"
mkdir -p .build
Scripts/build_engine.sh >/dev/null 2>.build/engine.log || { cat .build/engine.log >&2; exit 1; }
source Scripts/toolchain.sh
swift build -c "$kind" --product Kothabol ${swift_flags[@]+"${swift_flags[@]}"}
binary="$(swift build -c "$kind" --show-bin-path ${swift_flags[@]+"${swift_flags[@]}"})/Kothabol"
app="${KOTHABOL_APP:-build/Kothabol.app}"
# macOS takes the permissions away from a running app whose file is replaced
if pgrep -f "$app/Contents/MacOS/" >/dev/null; then echo "Kothabol is running from $app. Quit it first, or set KOTHABOL_APP to another place." >&2; exit 1; fi
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/Kothabol"
[ "$kind" = debug ] || strip -Sx "$app/Contents/MacOS/Kothabol" 2>/dev/null
cp Resources/Info.plist "$app/Contents/Info.plist"
cp Resources/models.json LICENSE NOTICE.md "$app/Contents/Resources/"
[ ! -e Resources/AppIcon.icns ] || cp Resources/AppIcon.icns "$app/Contents/Resources/"
codesign --force --options runtime --entitlements Resources/Kothabol.entitlements --sign "${KOTHABOL_SIGN:--}" "$app" 2>/dev/null
codesign --verify --strict "$app"
du -sh "$app"
