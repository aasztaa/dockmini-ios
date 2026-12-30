#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build

# Core unit tests (Foundation-only, no Apple UI frameworks required).
xcrun swiftc -swift-version 5 -parse-as-library Sources.swift Account.swift ../tests/CoreTests.swift -o build/CoreTests
./build/CoreTests

# Build unsigned iOS Simulator app to verify SwiftUI compilation and bundled resources.
xcodebuild -project MusicDock.xcodeproj -scheme DockMini -configuration Release \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build/DerivedData \
  CODE_SIGNING_ALLOWED=NO build

app=build/DerivedData/Build/Products/Release-iphonesimulator/DockMini.app
test -f "$app/DockMini"
test -f "$app/tide.lrc"
test -f "$app/tide.jpg"
test -f "$app/accounts.json"
ditto -c -k --keepParent "$app" build/DockMini-iOS-simulator.zip
du -sh "$app" build/DockMini-iOS-simulator.zip
