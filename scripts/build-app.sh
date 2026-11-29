#!/bin/bash
# Builds Toolbox.app into ./build and signs it.
#   --install   also copies it to /Applications and relaunches it there
#   --run       relaunch the build/ copy after building
# Signs with your Apple Development identity when one exists, so macOS keeps
# permissions across rebuilds; falls back to ad-hoc signing.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release

APP=build/Toolbox.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Toolbox "$APP/Contents/MacOS/Toolbox"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# Sparkle (auto-updates) ships as a framework the app loads from Contents/Frameworks.
mkdir -p "$APP/Contents/Frameworks"
ditto .build/release/Sparkle.framework "$APP/Contents/Frameworks/Sparkle.framework"

IDENTITY=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development|Developer ID Application/{print $2; exit}')
# Sign Sparkle's helpers and the framework with the same identity before the app itself.
codesign --force --deep --sign "${IDENTITY:--}" "$APP/Contents/Frameworks/Sparkle.framework"
codesign --force --sign "${IDENTITY:--}" "$APP"
echo "Built $APP (signed with ${IDENTITY:-ad-hoc identity})"

case "${1:-}" in
  --install)
    pkill -x Toolbox || true
    rm -rf /Applications/Toolbox.app
    cp -R "$APP" /Applications/Toolbox.app
    open /Applications/Toolbox.app
    echo "Installed and launched /Applications/Toolbox.app"
    ;;
  --run)
    pkill -x Toolbox || true
    open "$APP"
    echo "Launched $APP"
    ;;
esac
