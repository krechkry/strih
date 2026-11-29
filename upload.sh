#!/bin/bash
# Build the current branch and send it to App Store Connect (TestFlight), no Xcode clicking.
# Usage:  ./upload.sh      (from the strih folder, on the Mac Studio)
#
# Needs: Xcode signed in to the team KRYSTOF KRECHLER, and the "Apple Distribution: KRYSTOF KRECHLER"
# certificate on this Mac (the old one with the Š in the name gets rejected, see docs/app-store.md).
set -euo pipefail
cd "$(dirname "$0")"
export PATH="$HOME/.local/bin:$PATH"

[ -f Config/Local.xcconfig ] || echo "DEVELOPMENT_TEAM = 4VB98YF5CY" > Config/Local.xcconfig
# a fresh build number: each upload has to be newer than the last
echo "CURRENT_PROJECT_VERSION = $(date -u +%y%m%d%H%M)" > Config/BuildNumber.xcconfig
xcodegen generate

OUT="build/upload-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUT"
echo "Archiving $(git rev-parse --abbrev-ref HEAD) @ $(git rev-parse --short HEAD)..."
xcodebuild archive -project Bombocut.xcodeproj -scheme Bombocut -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$OUT/Bombocut.xcarchive" \
  -allowProvisioningUpdates > "$OUT/archive.log" 2>&1 || { grep -E ': error:' "$OUT/archive.log" | sort -u | head -20; echo "Archive failed, log: $OUT/archive.log"; exit 1; }

APP="$OUT/Bombocut.xcarchive/Products/Applications/Bombocut.app"
V=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Info.plist")
B=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Info.plist")
echo "Uploading $V ($B)..."
xcodebuild -exportArchive -archivePath "$OUT/Bombocut.xcarchive" -exportOptionsPlist Config/ExportOptions.plist \
  -exportPath "$OUT/export" -allowProvisioningUpdates > "$OUT/upload.log" 2>&1 || { grep -E 'error' "$OUT/upload.log" | tail -5; echo "Upload failed, log: $OUT/upload.log"; exit 1; }
echo "Uploaded $V ($B). App Store Connect processes it for 5 to 20 minutes, then it shows in TestFlight."
