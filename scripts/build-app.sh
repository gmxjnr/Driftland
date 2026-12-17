#!/bin/bash
# Builds Driftland.app into ./build.
#   ./scripts/build-app.sh            build only
#   ./scripts/build-app.sh --install  build, copy to /Applications and relaunch
#
# Optional environment (set by scripts/release.sh):
#   UNIVERSAL=1        build for Apple silicon and Intel
#   VERSION, BUILD     CFBundleShortVersionString / CFBundleVersion
#   FEED_URL           Sparkle appcast URL     (updates stay off without it)
#   ED_PUBLIC_KEY      Sparkle EdDSA public key
#   SIGN_IDENTITY      codesigning identity (default: Developer ID if present, else the first one)
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ "${UNIVERSAL:-0}" == "1" ]]; then
  swift build -c release --arch arm64 --arch x86_64
  PRODUCTS=$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)
else
  swift build -c release
  PRODUCTS=.build/release
fi
BIN=$PRODUCTS/Driftland
APP=build/Driftland.app
PLIST="$APP/Contents/Info.plist"
PB=/usr/libexec/PlistBuddy

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN" "$APP/Contents/MacOS/Driftland"
cp Support/Info.plist "$PLIST"
ditto "$PRODUCTS/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"

[[ -n "${VERSION:-}" ]] && $PB -c "Set :CFBundleShortVersionString $VERSION" "$PLIST"
[[ -n "${BUILD:-}" ]] && $PB -c "Set :CFBundleVersion $BUILD" "$PLIST"
if [[ -n "${FEED_URL:-}" && -n "${ED_PUBLIC_KEY:-}" ]]; then
  $PB -c "Add :SUFeedURL string $FEED_URL" "$PLIST"
  $PB -c "Add :SUPublicEDKey string $ED_PUBLIC_KEY" "$PLIST"
  $PB -c "Add :SUEnableAutomaticChecks bool true" "$PLIST"
  $PB -c "Add :SUScheduledCheckInterval integer 86400" "$PLIST"
fi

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

# Signing: Developer ID when available (needed for notarization), otherwise the first identity
# (keeps the Finder permission across rebuilds), otherwise ad-hoc.
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  IDS=$(security find-identity -v -p codesigning 2>/dev/null || true)
  SIGN_IDENTITY=$(echo "$IDS" | awk -F'"' '/Developer ID Application/ {print $2; exit}')
  [[ -z "$SIGN_IDENTITY" ]] && SIGN_IDENTITY=$(echo "$IDS" | awk 'NR==1 && /\)/ {print $2}')
  [[ -z "$SIGN_IDENTITY" ]] && SIGN_IDENTITY=-
fi
OPTS=(--force --sign "$SIGN_IDENTITY" --options runtime)
[[ "$SIGN_IDENTITY" == Developer\ ID* ]] && OPTS+=(--timestamp)

# Sparkle's helpers first (inside out), then the framework, then the app.
SP="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
codesign "${OPTS[@]}" "$SP/XPCServices/Installer.xpc"
codesign "${OPTS[@]}" --preserve-metadata=entitlements "$SP/XPCServices/Downloader.xpc"
codesign "${OPTS[@]}" "$SP/Autoupdate"
codesign "${OPTS[@]}" "$SP/Updater.app"
codesign "${OPTS[@]}" "$APP/Contents/Frameworks/Sparkle.framework"
codesign "${OPTS[@]}" --entitlements Support/Driftland.entitlements "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $APP (signed: $SIGN_IDENTITY)"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x Driftland 2>/dev/null && sleep 0.5 || true
  rm -rf /Applications/Driftland.app
  ditto "$APP" /Applications/Driftland.app
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/Driftland.app
  open /Applications/Driftland.app
  echo "Installed to /Applications/Driftland.app"
fi
