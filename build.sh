#!/bin/bash
# Builds dist/Hogwatch.app. Needs a Mac with Xcode or its command line tools.
# With --install also puts it into /Applications (or ~/Applications without the right to write there) and opens it.
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
APP=dist/Hogwatch.app
rm -rf dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Hogwatch "$APP/Contents/MacOS/Hogwatch"
cp -R Resources/Fonts "$APP/Contents/Resources/Fonts"
cp Info.plist "$APP/Contents/Info.plist"
swift tools/icon.swift dist/icon.iconset
iconutil -c icns dist/icon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
# For this machine only, not for giving to others. With a permanent signature (tools/signature.sh makes it once) macOS keeps
# the permission "Input Monitoring" after an update; without one the signature is new each time and macOS asks again.
IDENTITY=$(security find-identity -p codesigning 2>/dev/null | awk '/"Hogwatch Local Signing"/ {print $2; exit}')
codesign --force --sign "${IDENTITY:--}" "$APP"
if [ -n "$IDENTITY" ]; then echo "Signed with the permanent signature"; else echo "Signed for this build only"; fi
codesign --verify --strict "$APP"
ditto -c -k --keepParent "$APP" dist/Hogwatch.zip
echo "Built $APP"

if [ "${1:-}" = "--install" ]; then
  # Asked to quit, it first wakes the programs it has frozen.
  if pgrep -x Hogwatch >/dev/null; then
    osascript -e 'quit app "Hogwatch"' || true
    for _ in $(seq 20); do pgrep -x Hogwatch >/dev/null || break; sleep 0.5; done
  fi
  DIR=/Applications
  [ -w "$DIR" ] || DIR=~/Applications
  mkdir -p "$DIR"
  rm -rf "$DIR/Hogwatch.app"
  ditto "$APP" "$DIR/Hogwatch.app"
  # Earlier versions lived in the home folder: two copies would confuse Spotlight and the start at login.
  [ "$DIR" = ~/Applications ] || rm -rf ~/Applications/Hogwatch.app
  open "$DIR/Hogwatch.app"
  echo "Installed $DIR/Hogwatch.app"
fi
