#!/bin/bash
# Builds Notchkit.app into ./build and signs it.
#   --install   also copies it to /Applications and relaunches it there
#   --run       relaunch the build/ copy after building
# Signs with your Apple Development identity when one exists, so macOS keeps
# permissions across rebuilds; falls back to ad-hoc signing.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release

APP=build/Notchkit.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Notchkit "$APP/Contents/MacOS/Notchkit"
cp Resources/Info.plist "$APP/Contents/Info.plist"

IDENTITY=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development|Developer ID Application/{print $2; exit}')
codesign --force --sign "${IDENTITY:--}" "$APP"
echo "Built $APP (signed with ${IDENTITY:-ad-hoc identity})"

case "${1:-}" in
  --install)
    pkill -x Notchkit || true
    rm -rf /Applications/Notchkit.app
    cp -R "$APP" /Applications/Notchkit.app
    open /Applications/Notchkit.app
    echo "Installed and launched /Applications/Notchkit.app"
    ;;
  --run)
    pkill -x Notchkit || true
    open "$APP"
    echo "Launched $APP"
    ;;
esac
