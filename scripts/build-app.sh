#!/bin/bash
# Builds Driftland.app into ./build.
#   ./scripts/build-app.sh            build only
#   ./scripts/build-app.sh --install  build, copy to /Applications and relaunch
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN=.build/release/Driftland
APP=build/Driftland.app

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Driftland"
cp Support/Info.plist "$APP/Contents/Info.plist"

# App icon, drawn by the app's own renderer.
ICONSET=build/AppIcon.iconset
rm -rf "$ICONSET" && mkdir -p "$ICONSET"
"$BIN" --icon build/icon-1024.png
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  d=$((s * 2))
  sips -z $d $d build/icon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$APP/Contents/Resources/Raycast" && cp -R raycast "$APP/Contents/Resources/Raycast"

# Sign with a real identity when there is one, so macOS remembers the Finder permission
# across rebuilds; otherwise fall back to ad-hoc signing.
IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | awk 'NR==1 && /\)/ {print $2}')
codesign --force --sign "${IDENTITY:--}" "$APP" >/dev/null 2>&1
echo "Built $APP"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x Driftland 2>/dev/null && sleep 0.5 || true
  rm -rf /Applications/Driftland.app
  cp -R "$APP" /Applications/Driftland.app
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/Driftland.app
  open /Applications/Driftland.app
  echo "Installed to /Applications/Driftland.app"
fi
