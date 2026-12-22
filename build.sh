#!/bin/bash
# Builds dist/Hogwatch.app. Needs a Mac with Xcode or its command line tools.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
APP=dist/Hogwatch.app
rm -rf dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Hogwatch "$APP/Contents/MacOS/Hogwatch"
cp Info.plist "$APP/Contents/Info.plist"
swift tools/icon.swift dist/icon.iconset
iconutil -c icns dist/icon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
# Signed for this machine only: enough for personal use, not for giving to others.
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"
ditto -c -k --keepParent "$APP" dist/Hogwatch.zip
echo "Built $APP"
