#!/bin/bash
# Builds "Plume.app" (universal: Apple Silicon + Intel) into app/dist/.
#
#   ./scripts/build.sh                 # signed with your Developer ID (if in the Keychain) AND notarised
#   NOTARIZE=0 ./scripts/build.sh      # signed, skip notarisation (faster while iterating)
#   SIGN_IDENTITY=- ./scripts/build.sh # ad-hoc signed (contributors without a Developer ID)
#
# Notarisation uses the notarytool profile in NOTARY_PROFILE (default "pocket-album"). Create it once with:
#   xcrun notarytool store-credentials pocket-album --apple-id <apple id> --team-id <team id>

set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
DIST="$ROOT/dist"
APP="$DIST/Plume.app"

# App icon (generated from code, so it's reviewable and needs no design tools).
if [[ ! -f Resources/AppIcon.icns ]]; then
  echo "Drawing the app icon…"
  ICONSET="$(mktemp -d)/AppIcon.iconset"
  mkdir -p "$ICONSET"
  swift scripts/make-icon.swift "$ICONSET/icon_512x512@2x.png" >/dev/null
  for s in 16 32 128 256 512; do
    sips -z $s $s "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
    d=$((s * 2))
    [[ $s != 512 ]] && sips -z $d $d "$ICONSET/icon_512x512@2x.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o Resources/AppIcon.icns
fi

# Sign with the Developer ID in the Keychain when there is one.
if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)"
fi
[[ "${SIGN_IDENTITY:-}" == "-" ]] && SIGN_IDENTITY=""

echo "Compiling (universal)…"
swift build -c release --arch arm64 --arch x86_64 2>&1 | grep -E "error|warning: |Compiling|Build complete" || true
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Plume"
[[ -x "$BIN" ]] || { echo "Build failed." >&2; exit 1; }

echo "Assembling the app bundle…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Plume"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

if [[ -n "${VERSION:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
fi
if [[ -n "${BUILD_NUMBER:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP/Contents/Info.plist"
fi

if [[ -n "${SIGN_IDENTITY:-}" ]]; then
  echo "Signing with $SIGN_IDENTITY…"
  codesign --force --options runtime --timestamp --entitlements Resources/Plume.entitlements \
    --sign "$SIGN_IDENTITY" "$APP"
else
  codesign --force --sign - "$APP"
fi
codesign --verify --strict "$APP"

# Notarise and staple, so the app opens on any Mac without a warning.
if [[ -n "${SIGN_IDENTITY:-}" && "$SIGN_IDENTITY" == Developer\ ID* && "${NOTARIZE:-1}" != 0 ]]; then
  PROFILE="${NOTARY_PROFILE:-pocket-album}"
  echo "Notarising with profile \"$PROFILE\" (a few minutes)…"
  ZIP="$DIST/notarize.zip"
  ditto -c -k --keepParent "$APP" "$ZIP"
  xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait
  rm -f "$ZIP"
  xcrun stapler staple "$APP"
  spctl -a -vv "$APP" 2>&1 | grep -q "Notarized Developer ID" || { echo "Gatekeeper doesn't accept the app as notarised." >&2; exit 1; }
  echo "Notarised: Gatekeeper accepts it."
else
  echo "Not notarised (no Developer ID, or NOTARIZE=0)."
fi

echo "Built: $APP"
