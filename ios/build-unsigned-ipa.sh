#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build

# Build an arm64 device slice without code signature.
# Sideloadly will sign this IPA with the user's own Apple ID on Windows.
xcodebuild -project MusicDock.xcodeproj -scheme DockMini -configuration Release \
  -destination 'generic/platform=iOS' -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build

app="$(find build/DerivedData/Build/Products -path '*iphoneos*' -name DockMini.app -type d | head -1)"
test -n "$app" || { echo "ERROR: device .app not found" >&2; exit 1; }
test -f "$app/DockMini"
test -f "$app/Info.plist"
test -f "$app/tide.jpg"
test -f "$app/tide.lrc"

echo "--- Architecture check (must contain arm64, not simulator) ---"
lipo -info "$app/DockMini"
lipo -info "$app/DockMini" | grep -q 'arm64'
if lipo -info "$app/DockMini" | grep -q 'simulator'; then
  echo "ERROR: simulator slice detected, not installable on a real iPhone" >&2
  exit 1
fi

rm -rf build/ipa
mkdir -p build/ipa/Payload
cp -R "$app" build/ipa/Payload/
(cd build/ipa && zip -qry ../DockMini-unsigned.ipa Payload)
ls -lh build/DockMini-unsigned.ipa
