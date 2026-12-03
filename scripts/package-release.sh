#!/bin/bash
# Build a universal (Apple silicon + Intel) Rem.app and package it as a drag-to-Applications DMG.
#   scripts/package-release.sh   →   build/release/Rem-<version>.dmg (+ .sha256)
# Needs `uv` (brew install uv) to run dmgbuild, which lays out the installer window without Finder scripting.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Resources/Info.plist)
scripts/build-app.sh --no-install --universal

mkdir -p build/dmg build/release
xcrun swift tools/make_dmg_background.swift build/dmg >/dev/null
tiffutil -cathidpicheck build/dmg/bg.png build/dmg/bg@2x.png -out build/dmg/bg.tiff 2>/dev/null

DMG="build/release/Rem-$VERSION.dmg"
rm -f "$DMG"
uvx --quiet dmgbuild -s tools/dmg_settings.py -D app=build/Rem.app -D background=build/dmg/bg.tiff "Rem" "$DMG"
codesign --force --sign "Rem Local Dev" --timestamp=none "$DMG" 2>/dev/null || true

shasum -a 256 "$DMG" | sed 's| build/release/| |' > "$DMG.sha256"
cat "$DMG.sha256"
echo "release: $DMG ($(du -h "$DMG" | cut -f1))"
