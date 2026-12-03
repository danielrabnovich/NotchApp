#!/bin/bash
# Builds NotchApp for iPhone and uploads it to App Store Connect, for TestFlight.
#   iOS/scripts/testflight.sh            upload (internal testers get it once Apple has processed it)
#   EXPORT_ONLY=1 iOS/scripts/testflight.sh   make build/export/NotchApp.ipa without uploading
#
# Signing without a registered device: the archive is made unsigned, the entitlements are put
# back on it with an ad-hoc signature (an unsigned archive would lose them: no iCloud, no App
# Group), and the export signs it for distribution through Xcode's cloud signing, registering any
# App ID or capability it needs. Xcode must be signed in to the team's account (Settings › Accounts),
# or, steadier (Xcode's sign-in lapses now and then), an App Store Connect API key is used when
# ~/Library/Developer/NotchApp/asc.env sets ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_PATH (the .p8).
# The key stays outside the repo, which is public.
set -euo pipefail
cd "$(dirname "$0")/.."

AUTH=()
ASC_ENV="$HOME/Library/Developer/NotchApp/asc.env"
[ -f "$ASC_ENV" ] && source "$ASC_ENV"
if [ -n "${ASC_KEY_ID:-}" ] && [ -n "${ASC_ISSUER_ID:-}" ] && [ -f "${ASC_KEY_PATH:-}" ]; then
  AUTH=(-authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
  echo "▸ Signing in with App Store Connect API key $ASC_KEY_ID"
fi

# Day.time ("20261201.1026"): counts up, and each part fits in 32 bits.
BUILD="${BUILD:-$(date +%Y%m%d).$(date +%H%M)}"
ARCHIVE=build/NotchApp.xcarchive
rm -rf "$ARCHIVE" build/export

echo "▸ Generating the project…"
xcodegen -q

echo "▸ Archiving (build $BUILD)…"
xcodebuild -project NotchApp.xcodeproj -scheme NotchApp -configuration Release -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE" CURRENT_PROJECT_VERSION="$BUILD" CODE_SIGNING_ALLOWED=NO archive > build/archive.log 2>&1 \
  || { grep -E "error:" build/archive.log | sort -u; echo "✗ Archive failed (build/archive.log)"; exit 1; }

echo "▸ Restoring entitlements…"
APP="$ARCHIVE/Products/Applications/NotchApp.app"
codesign -f -s - --entitlements Widgets/NotchWidgets.entitlements "$APP/PlugIns/NotchWidgets.appex"
codesign -f -s - --entitlements Share/NotchShare.entitlements "$APP/PlugIns/NotchShare.appex"
codesign -f -s - --entitlements NotchApp/NotchApp.entitlements "$APP"

OPTIONS=build/ExportOptions.plist
cp scripts/ExportOptions.plist "$OPTIONS"
[ "${EXPORT_ONLY:-}" = "1" ] || /usr/libexec/PlistBuddy -c "Set :destination upload" "$OPTIONS"

echo "▸ Signing for distribution$([ "${EXPORT_ONLY:-}" = "1" ] || echo " and uploading")…"
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$OPTIONS" -exportPath build/export \
  -allowProvisioningUpdates ${AUTH[@]+"${AUTH[@]}"} > build/export.log 2>&1 \
  || { grep -iE "error" build/export.log | sort -u; echo "✗ Export failed (build/export.log)"
       grep -q "Xcode-Username\|Failed to Use Accounts" build/export.log && [ ${#AUTH[@]} -eq 0 ] \
         && echo "  Xcode's sign-in lapsed: sign in again (Xcode › Settings › Accounts), or set up $ASC_ENV"
       exit 1; }

if [ "${EXPORT_ONLY:-}" = "1" ]; then
  echo "✓ build/export/NotchApp.ipa (build $BUILD)"
else
  echo "✓ Uploaded build $BUILD. TestFlight shows it once Apple has processed it (usually 10-30 minutes)."
fi
