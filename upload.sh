#!/bin/bash
# Build the current branch and send it to App Store Connect (TestFlight), no Xcode clicking.
# Usage:  ./upload.sh       iPhone and iPad (from the strih folder, on the Mac Studio)
#         ./upload.sh mac   the Mac app (Mac Catalyst, same app record and purchase), see docs/mac.md
#
# Needs: the "Apple Distribution: KRYSTOF KRECHLER" certificate on this Mac (the old one with the Š in the name
# gets rejected, see docs/app-store.md), and one of:
# - an App Store Connect API key (doesn't expire): ~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8 and
#   ~/.appstoreconnect/bombocut.env with ASC_KEY_ID=... and ASC_ISSUER_ID=... (never in git)
# - or Xcode signed in to the team KRYSTOF KRECHLER (Settings, Apple Accounts; this sign-in expires now and then)
# The Mac also needs the "3rd Party Mac Developer Installer" certificate (the upload is a signed installer package) and
# the "Bombocut Mac App Store" provisioning profile on this Mac (Config/ExportOptions-mac.plist names them).
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$HOME/.local/bin:$PATH"

PLATFORM="${1:-ios}"
case "$PLATFORM" in
  ios) DEST='generic/platform=iOS'; INFO=Info.plist; EXPORT=Config/ExportOptions.plist ;;
  # Mac: manual signing on export (the API key has no cloud signing), see docs/app-store.md
  mac) DEST='generic/platform=macOS,variant=Mac Catalyst'; INFO=Contents/Info.plist; EXPORT=Config/ExportOptions-mac.plist ;;
  *) echo "Usage: ./upload.sh [mac]"; exit 1 ;;
esac

AUTH=()
ENV_FILE="$HOME/.appstoreconnect/bombocut.env"
if [ -f "$ENV_FILE" ]; then
  # shellcheck disable=SC1090
  source "$ENV_FILE"
  KEY="$HOME/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID:-}.p8"
  if [ -n "${ASC_KEY_ID:-}" ] && [ -n "${ASC_ISSUER_ID:-}" ] && [ -f "$KEY" ]; then
    AUTH=(-authenticationKeyPath "$KEY" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
    echo "Signing in with the App Store Connect API key."
  else
    echo "bombocut.env found but the key is incomplete: using the Xcode sign-in."
  fi
fi

[ -f Config/Local.xcconfig ] || echo "DEVELOPMENT_TEAM = 4VB98YF5CY" > Config/Local.xcconfig
# a fresh build number: each upload has to be newer than the last
echo "CURRENT_PROJECT_VERSION = $(date -u +%y%m%d%H%M)" > Config/BuildNumber.xcconfig
xcodegen generate

OUT="build/upload-$PLATFORM-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUT"
echo "Archiving $(git rev-parse --abbrev-ref HEAD) @ $(git rev-parse --short HEAD) for $PLATFORM..."
xcodebuild archive -project Bombocut.xcodeproj -scheme Bombocut -configuration Release \
  -destination "$DEST" -archivePath "$OUT/Bombocut.xcarchive" \
  -allowProvisioningUpdates ${AUTH[@]+"${AUTH[@]}"} > "$OUT/archive.log" 2>&1 || { grep -E ': error:' "$OUT/archive.log" | sort -u | head -20; echo "Archive failed, log: $OUT/archive.log"; exit 1; }

APP="$OUT/Bombocut.xcarchive/Products/Applications/Bombocut.app"
V=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/$INFO")
B=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/$INFO")
echo "Uploading $V ($B)..."
xcodebuild -exportArchive -archivePath "$OUT/Bombocut.xcarchive" -exportOptionsPlist "$EXPORT" \
  -exportPath "$OUT/export" -allowProvisioningUpdates ${AUTH[@]+"${AUTH[@]}"} > "$OUT/upload.log" 2>&1 || { grep -E 'error' "$OUT/upload.log" | tail -5; grep -q "Failed to Use Accounts" "$OUT/upload.log" && echo "Xcode lost the App Store Connect sign-in: open Xcode, Settings, Apple Accounts, your account (or set up the API key, docs/app-store.md)."; echo "Upload failed, log: $OUT/upload.log"; exit 1; }
echo "Uploaded $PLATFORM $V ($B). App Store Connect processes it for 5 to 20 minutes, then it shows in TestFlight."

# "What to Test" in TestFlight: the full list from docs/co-testovat.md (update it before every upload)
if [ ${#AUTH[@]} -gt 0 ] && [ -f docs/co-testovat.md ]; then
  echo "Waiting for Apple to process the build, then filling in What to Test..."
  python3 -I ./tf-what-to-test.py "$B" docs/co-testovat.md || echo "What to Test not filled in, run later: ./tf-what-to-test.py $B"
else
  echo "What to Test skipped (needs the API key and docs/co-testovat.md)."
fi
