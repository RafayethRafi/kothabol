#!/bin/bash
# Makes dist/Kothabol-VERSION.dmg from a fresh release build, and its checksum.
set -euo pipefail
cd "$(dirname "$0")/.."
export KOTHABOL_APP=.build/release-app/Kothabol.app
Scripts/make_app.sh release
version="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
ditto "$KOTHABOL_APP" "$stage/Kothabol.app"
ln -s /Applications "$stage/Applications"
mkdir -p dist
hdiutil create -quiet -volname Kothabol -srcfolder "$stage" -fs HFS+ -format ULFO -ov "dist/Kothabol-$version.dmg"
hdiutil verify -quiet "dist/Kothabol-$version.dmg"
(cd dist && shasum -a 256 "Kothabol-$version.dmg" | tee "Kothabol-$version.dmg.sha256")
