#!/bin/bash
# Makes a shareable release:  ./scripts/release.sh 1.0.0
#   1. universal build, version stamped, Sparkle feed + key baked in
#   2. signed with Developer ID (hardened runtime) when you have one
#   3. Driftland-<version>.dmg with an Applications shortcut
#   4. notarized + stapled when a Developer ID and the "driftland-notary" profile exist
#   5. dist/appcast.xml for Sparkle (signed with the EdDSA key in your keychain)
# Publish afterwards with:  ./scripts/release.sh 1.0.0 --publish   (GitHub release via gh)
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=${1:?usage: release.sh <version> [--publish]}
BUILD=$(git rev-list --count HEAD)
SPARKLE_BIN=.build/artifacts/sparkle/Sparkle/bin
[[ -f release.local.env ]] && source release.local.env

# GitHub repo from the origin remote (owner/name); the feed lives on the latest release.
REPO=${REPO:-$(git remote get-url origin 2>/dev/null | sed -E 's#.*github.com[:/]([^/]+/[^/.]+)(\.git)?$#\1#' || true)}
if [[ -n "$REPO" ]]; then
  FEED_URL="https://github.com/$REPO/releases/latest/download/appcast.xml"
  DOWNLOAD_PREFIX="https://github.com/$REPO/releases/download/v$VERSION"
else
  echo "⚠︎ No GitHub remote: building without automatic updates."
  FEED_URL=""
fi

ED_PUBLIC_KEY=""
if [[ -n "$FEED_URL" ]]; then
  ED_PUBLIC_KEY=$("$SPARKLE_BIN/generate_keys" -p 2>/dev/null) || ED_PUBLIC_KEY=""
  [[ "$ED_PUBLIC_KEY" =~ ^[A-Za-z0-9+/=]{40,}$ ]] || ED_PUBLIC_KEY=""
  if [[ -z "$ED_PUBLIC_KEY" ]]; then
    echo "Creating the Sparkle update-signing key in your login keychain (back it up: generate_keys -x)…"
    "$SPARKLE_BIN/generate_keys" >/dev/null
    ED_PUBLIC_KEY=$("$SPARKLE_BIN/generate_keys" -p)
  fi
fi

UNIVERSAL=1 VERSION="$VERSION" BUILD="$BUILD" FEED_URL="$FEED_URL" ED_PUBLIC_KEY="$ED_PUBLIC_KEY" \
  ./scripts/build-app.sh

SIGNER=$(codesign -dv --verbose=2 build/Driftland.app 2>&1 | awk -F= '/^Authority=/ && !s {s=$2} END {print s}')
mkdir -p dist
DMG=dist/Driftland-$VERSION.dmg
STAGE=$(mktemp -d)
ditto build/Driftland.app "$STAGE/Driftland.app"
ln -s /Applications "$STAGE/Applications"
if [[ "$SIGNER" != Developer\ ID* ]]; then
  # Not notarized: tell people how to open it the first time.
  cp Support/FirstOpen.txt "$STAGE/If Driftland won't open.txt"
fi
rm -f "$DMG"
hdiutil create -quiet -volname "Driftland $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG"
rm -rf "$STAGE"
[[ "$SIGNER" == Developer\ ID* ]] && codesign --force --timestamp --sign "$SIGNER" "$DMG"

if [[ "$SIGNER" == Developer\ ID* ]] && xcrun notarytool history --keychain-profile driftland-notary >/dev/null 2>&1; then
  echo "Notarizing (a few minutes)…"
  xcrun notarytool submit "$DMG" --keychain-profile driftland-notary --wait
  xcrun stapler staple "$DMG"
  NOTE="notarized"
else
  NOTE="not notarized: people open it once via System Settings › Privacy & Security › Open Anyway (see the note in the dmg)"
fi

if [[ -n "$FEED_URL" ]]; then
  SIG=$("$SPARKLE_BIN/sign_update" "$DMG")   # sparkle:edSignature="…" length="…"
  [[ "$SIG" == sparkle:edSignature=* ]] || { echo "Signing the update failed: $SIG"; exit 1; }
  MIN_OS=$(/usr/libexec/PlistBuddy -c "Print :LSMinimumSystemVersion" build/Driftland.app/Contents/Info.plist 2>/dev/null || echo 14.0)
  cat > dist/appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Driftland</title>
    <item>
      <title>Driftland $VERSION</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$MIN_OS</sparkle:minimumSystemVersion>
      <enclosure url="$DOWNLOAD_PREFIX/Driftland-$VERSION.dmg" $SIG type="application/octet-stream"/>
    </item>
  </channel>
</rss>
XML
fi

echo "✓ $DMG  —  signed by: ${SIGNER:-ad-hoc}, $NOTE"

if [[ "${2:-}" == "--publish" ]]; then
  [[ -n "$REPO" ]] || { echo "No GitHub remote to publish to."; exit 1; }
  gh release create "v$VERSION" "$DMG" dist/appcast.xml --repo "$REPO" --title "Driftland $VERSION" --generate-notes
fi
