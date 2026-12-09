#!/bin/bash
# Builds an optimised Converter.app and packs it into a DMG for sharing:
#
#   .build/dist/Converter-<version>.dmg          the app and an Applications shortcut
#   .build/dist/Converter-<version>.dmg.sha256   its checksum, to publish alongside it
#
# Run it with `make dmg`.
#
# Without a Developer ID the app is signed "ad hoc": it runs on this Mac, but on other Macs
# macOS blocks the first launch until the person clicks Open Anyway in System Settings ›
# Privacy & Security. With an Apple Developer Program membership, set these two and run again
# to sign and notarize, so it opens anywhere without a warning:
#
#   CONVERTER_SIGNING_IDENTITY   the certificate's name, as `security find-identity -v -p codesigning`
#                                lists it, e.g. "Developer ID Application: Your Name (TEAMID)"
#   CONVERTER_NOTARY_PROFILE     a keychain profile made once with
#                                `xcrun notarytool store-credentials <name>`
#
# Nothing here needs a password: notarytool reads the stored profile from the keychain.

set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
DERIVED="$ROOT/.build/DerivedData"
OUT="$ROOT/.build/dist"
APP="$DERIVED/Build/Products/Release/Converter.app"
IDENTITY=${CONVERTER_SIGNING_IDENTITY:-}
PROFILE=${CONVERTER_NOTARY_PROFILE:-}

step() { printf '\n▸ %s\n' "$*"; }
die() { printf 'make-dmg: %s\n' "$*" >&2; exit 1; }

if [ -n "$PROFILE" ] && [ -z "$IDENTITY" ]; then
    die "notarizing needs a Developer ID: set CONVERTER_SIGNING_IDENTITY too"
fi

cd "$ROOT"
step "Building the release version"
xcodegen generate --quiet
xcodebuild -project Converter.xcodeproj -scheme Converter -configuration Release \
    -derivedDataPath "$DERIVED" build 2>&1 | grep -E 'error:|\*\* BUILD' || true
[ -d "$APP" ] || die "the build didn't produce $APP"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")
echo "Converter $VERSION for $(lipo -archs "$APP/Contents/MacOS/Converter")"

if [ -n "$IDENTITY" ]; then
    step "Signing with $IDENTITY"
    # --options runtime keeps the hardened runtime that notarization requires.
    codesign --force --timestamp --options runtime --sign "$IDENTITY" "$APP"
fi
codesign --verify --deep --strict "$APP"
# The app needs no entitlements, and must have the hardened runtime (PLAN.md, Phase 9).
# The output is kept first and searched after: piping codesign into `grep -q` can fail under
# `pipefail` when grep stops reading early.
ENTITLEMENTS=$(codesign -d --entitlements - "$APP" 2>/dev/null || true)
case "$ENTITLEMENTS" in
    *"[Key]"*) die "the app has entitlements it shouldn't: $ENTITLEMENTS" ;;
esac
SIGNATURE=$(codesign -dv "$APP" 2>&1)
case "$SIGNATURE" in
    *flags=*runtime*) ;;
    *) die "the app is missing the hardened runtime" ;;
esac

if [ -n "$PROFILE" ]; then
    step "Notarizing the app with Apple (this can take a few minutes)"
    ZIP="$OUT/Converter-notarize.zip"
    mkdir -p "$OUT"
    ditto -c -k --keepParent "$APP" "$ZIP"
    xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait
    xcrun stapler staple "$APP"
    rm -f "$ZIP"
fi

step "Making the DMG"
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"  # So the DMG shows "drag Converter to Applications".
mkdir -p "$OUT"
DMG="$OUT/Converter-$VERSION.dmg"
hdiutil create -quiet -volname "Converter" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG"

if [ -n "$IDENTITY" ]; then
    codesign --force --timestamp --sign "$IDENTITY" "$DMG"
fi
if [ -n "$PROFILE" ]; then
    step "Notarizing the DMG"
    xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
    xcrun stapler staple "$DMG"
fi

step "Checking"
hdiutil verify -quiet "$DMG"
(cd "$OUT" && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256")

echo
echo "Made $DMG ($(du -h "$DMG" | cut -f1 | tr -d ' '))"
echo "SHA-256 $(cut -d' ' -f1 "$DMG.sha256")"
if [ -z "$IDENTITY" ]; then
    echo "Signed ad hoc: on other Macs, the first launch needs Open Anyway in System Settings › Privacy & Security."
elif [ -z "$PROFILE" ]; then
    echo "Signed with a Developer ID but not notarized: set CONVERTER_NOTARY_PROFILE to notarize."
fi
