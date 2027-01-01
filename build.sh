#!/bin/bash
# Builds NotchApp.app into ./build (no Xcode required — Command Line Tools are enough).
#   ./build.sh           release build (with debug hooks, for testing on this Mac)
#   ./build.sh install   also copy to /Applications and launch it
# Environment:
#   VERSION, BUILD       version (1.0.0) and build number (1)
#   PUBLIC=1             a build for other people (scripts/release.sh sets it): no debug hooks,
#                        and it must be signed with a Developer ID unless ALLOW_DEV_SIGNING=1
#   SIGN_IDENTITY        the signing identity to use (default: the Developer ID when there is one,
#                        else the first found). Releases are Developer ID, and macOS keeps privacy
#                        grants per signature: a test build signed any other way loses them all.
#   RELEASES_REPO        the GitHub repo (owner/name) the updater reads releases from
#   TRUSTED_TEAMS        other signing team IDs this build accepts updates from (space separated):
#                        how users move to a new team. See RELEASING.md.
#   ICLOUD_PROFILE       a Mac provisioning profile for this bundle ID with iCloud (CloudKit): it's
#                        embedded and the app is signed with the iCloud entitlements, which turns on
#                        sync with the iPhone app. Without it, sync stays off (the build is otherwise
#                        the same). Restricted entitlements without a profile stop the app at launch.
#                        Default: with a Developer ID, ~/Library/Developer/NotchApp/
#                        NotchApp_DeveloperID.provisionprofile when it's there (as releases use).
#   ICLOUD_ENV           Development (default) or Production (default for PUBLIC=1 and for the
#                        default Developer ID profile). TestFlight
#                        iPhone builds use Production: a Mac build that syncs with one needs it too.
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="NotchApp"
BUNDLE_ID="${BUNDLE_ID:-com.notchapp.NotchApp}"
VERSION="${VERSION:-1.0.0}"
BUILD="${BUILD:-1}"
PUBLIC="${PUBLIC:-0}"
TRUSTED_TEAMS="${TRUSTED_TEAMS:-}"
# Where the updater looks for releases (owner/repo on GitHub); empty keeps the app's default.
RELEASES_REPO="${RELEASES_REPO:-}"
APP="build/$APP_NAME.app"
# CFBundleShortVersionString takes numbers only: a beta's "1.13.0-beta.2" is stamped 1.13.0 there,
# and in full in NotchAppVersion (what the updater compares).
SHORT_VERSION="${VERSION%%-*}"

# Public builds compile without the debug hooks and in their own folder, so switching between them
# and everyday builds doesn't rebuild everything each time.
if [ "$PUBLIC" = "1" ]; then
  BUILD_PATH=".build/public"; SWIFT_FLAGS=()
else
  BUILD_PATH=".build"; SWIFT_FLAGS=(-Xswiftc -DNOTCH_DEBUG)
fi

echo "▸ Compiling Swift…"
mkdir -p build
# A failed build leaves the last good binary in place: stop here rather than package that.
if ! swift build -c release --build-path "$BUILD_PATH" ${SWIFT_FLAGS[@]+"${SWIFT_FLAGS[@]}"} > build/swift-build.log 2>&1; then
  grep -E "error:" build/swift-build.log || tail -20 build/swift-build.log
  echo "✗ Build failed"; exit 1
fi
grep -vE "^\[|Compiling|Write swift-version|Building for|Build complete|warning:|^ *\||^ *[0-9]+ \||^ *\`-" build/swift-build.log || true
WARNINGS=$(grep -c "warning:" build/swift-build.log || true)
[ "$WARNINGS" != "0" ] && echo "  ($WARNINGS compiler warnings: see build/swift-build.log)"
BIN="$BUILD_PATH/release/$APP_NAME"

echo "▸ Compiling media adapter…"
mkdir -p build
clang -dynamiclib -fobjc-arc -O2 -framework Foundation -framework AppKit \
  -arch arm64 -arch x86_64 -mmacosx-version-min=14.2 -w \
  -o build/MediaAdapter.dylib MediaAdapter/MediaAdapter.m

echo "▸ Assembling bundle…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"
# The `notch` command (scripts, coding agents' hooks and MCP) lives beside it.
cp "$BUILD_PATH/release/notch" "$APP/Contents/MacOS/notch"
cp build/MediaAdapter.dylib MediaAdapter/adapter.pl "$APP/Contents/Resources/"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
# The emoji picker's list (scripts/build-emoji.py makes it).
cp Resources/Emoji.json "$APP/Contents/Resources/"
# Cities, for how far and what time (scripts/build-places.py makes it).
cp Resources/Places.tsv "$APP/Contents/Resources/"
cp -R Resources/RouterModel.mlmodelc "$APP/Contents/Resources/"
# Its training questions and benchmark: RoutingMemory retrains it on this Mac with the person's corrections.
cp scripts/routing/train.jsonl "$APP/Contents/Resources/RouterTraining.jsonl"
cp scripts/routing/bench.jsonl "$APP/Contents/Resources/RouterBench.jsonl"
# Licences of the code NotchApp ships with (Settings → About → Acknowledgements).
cp Resources/Acknowledgements.md "$APP/Contents/Resources/"
# Packages' resources (FluidAudio's): their code looks for them in the app's Resources.
for b in "$BUILD_PATH"/release/*.bundle; do [ -d "$b" ] && cp -R "$b" "$APP/Contents/Resources/"; done

# What Search answers questions about NotchApp from: the guide, every setting and the changelog.
echo "▸ Building help…"
python3 scripts/build-help.py "$APP/Contents/Resources/Help.json" || echo "  (skipped: help answers will be unavailable)"

# The App Intents (Shortcuts, Siri) metadata, as Xcode would extract it: needs Xcode's toolchain.
if TOOL=$(xcrun --find appintentsmetadataprocessor 2>/dev/null); then
  echo "▸ Extracting App Intents…"
  META=build/appintents
  rm -rf "$META" && mkdir -p "$META/out"
  find "$PWD/$BUILD_PATH" -path "*/Release/*" -name "*.swiftconstvalues" > "$META/constvals.list"
  find "$PWD/Sources/NotchApp" -name "*.swift" > "$META/sources.list"
  if xcrun appintentsmetadataprocessor --output "$META/out" \
       --toolchain-dir "$(dirname "$(dirname "$(dirname "$TOOL")")")" --module-name "$APP_NAME" \
       --sdk-root "$(xcrun --show-sdk-path)" --xcode-version "$(xcodebuild -version | awk '/Build version/{print $3}')" \
       --platform-family macOS --deployment-target 14.2 --target-triple "$(uname -m)-apple-macos14.2" \
       --source-file-list "$META/sources.list" --swift-const-vals-list "$META/constvals.list" \
       --binary-file "$BIN" > "$META/log.txt" 2>&1 && [ -d "$META/out/Metadata.appintents" ]; then
    cp -R "$META/out/Metadata.appintents" "$APP/Contents/Resources/"
  else
    echo "  (skipped: see $META/log.txt)"
  fi
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>$APP_NAME</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$SHORT_VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>NotchAppVersion</key><string>$VERSION</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
  <key>NSHumanReadableCopyright</key><string>© $(date +%Y) NotchApp</string>
$( [ -n "$RELEASES_REPO" ] && printf '  <key>NotchAppReleasesRepo</key><string>%s</string>\n' "$RELEASES_REPO" )
  <key>NotchAppTrustedTeams</key><array>$(for t in $TRUSTED_TEAMS; do printf '<string>%s</string>' "$t"; done)</array>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.2</string>
  <key>LSUIElement</key><true/>
  <key>CFBundleURLTypes</key>
  <array><dict>
    <key>CFBundleURLName</key><string>$BUNDLE_ID</string>
    <key>CFBundleURLSchemes</key><array><string>notchapp</string></array>
  </dict></array>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>NotchApp's LocalSend zone finds the phones and computers on your network that run LocalSend, to send them files.</string>
  <key>NSCameraUsageDescription</key><string>NotchApp's camera mirror shows a preview of yourself before a call.</string>
  <key>NSAppleEventsUsageDescription</key><string>NotchApp's Controls switch Dark Mode and empty the Trash, its app actions read the files selected in Finder and copy the song playing in Spotify, replies to a coding agent are typed into its own Terminal or iTerm2 tab, and Recall (when it's on) asks your browser which page is open.</string>
  <key>NSAudioCaptureUsageDescription</key><string>NotchApp's sound mixer adjusts each app's volume by routing its audio through NotchApp, and live captions turn what's playing into text on this Mac.</string>
  <key>NSMicrophoneUsageDescription</key><string>NotchApp turns your side of a call into text on this Mac when you've asked it to transcribe calls, and listens for sounds like a doorbell while you wear headphones if you've turned sound alerts on.</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>Live captions and call transcripts are turned into text on this Mac.</string>
  <key>NSLocationWhenInUseUsageDescription</key><string>NotchApp works out when to leave for events with a place, and shows the Wi-Fi network's name.</string>
  <key>NSContactsUsageDescription</key><string>NotchApp shows today's birthdays from your contacts.</string>
  <key>NSCalendarsFullAccessUsageDescription</key><string>NotchApp shows today's events and alerts you before meetings.</string>
  <key>NSCalendarsUsageDescription</key><string>NotchApp shows today's events and alerts you before meetings.</string>
  <key>NSDesktopFolderUsageDescription</key><string>NotchApp shows previews of screenshots and files on your shelf.</string>
  <key>NSDocumentsFolderUsageDescription</key><string>NotchApp shows previews of files on your shelf.</string>
  <key>NSDownloadsFolderUsageDescription</key><string>NotchApp shows previews of files on your shelf.</string>
</dict>
</plist>
PLIST

# Debug symbols for reading crash reports from other Macs, gathered before they're stripped below.
# scripts/release.sh keeps each release's dSYM (crash reports name the build's UUID).
rm -rf "build/$APP_NAME.app.dSYM" "build/notch.dSYM"
dsymutil "$BIN" -o "build/$APP_NAME.app.dSYM" 2>/dev/null || echo "  (no dSYM: dsymutil failed)"
dsymutil "$BUILD_PATH/release/notch" -o "build/notch.dSYM" 2>/dev/null || true

# The linker leaves a map back to this Mac's build folders (for debuggers here); copies elsewhere
# would carry its paths, user name included.
strip -S "$APP/Contents/MacOS/$APP_NAME" "$APP/Contents/MacOS/notch"

echo "▸ Signing…"
# A stable identity keeps macOS privacy grants (Accessibility, Calendar…) across rebuilds;
# ad-hoc signatures change every build, so macOS asks again each time.
IDENTITIES=$(security find-identity -v -p codesigning 2>/dev/null || true)
DEVID=$(echo "$IDENTITIES" | grep -m1 -oE '"Developer ID Application[^"]*"' | tr -d '"' || true)
ANY=$(echo "$IDENTITIES" | grep -m1 -oE '"(Apple Development|Developer ID Application)[^"]*"' | tr -d '"' || true)
if [ -n "${SIGN_IDENTITY:-}" ]; then IDENTITY="$SIGN_IDENTITY"
elif [ "$PUBLIC" = "1" ]; then IDENTITY="${DEVID:-}"
else IDENTITY="${DEVID:-${ANY:-}}"; fi
if [ "$PUBLIC" = "1" ] && [[ "$IDENTITY" != "Developer ID Application"* ]]; then
  if [ "${ALLOW_DEV_SIGNING:-}" = "1" ] && [ -n "$ANY" ]; then
    IDENTITY="${IDENTITY:-$ANY}"
    echo "  ! not a Developer ID: other Macs' Gatekeeper will block this build"
  else
    echo "✗ A public build needs a Developer ID Application certificate (ALLOW_DEV_SIGNING=1 to sign with $ANY)"; exit 1
  fi
fi
# A secure timestamp is required for notarization; ad-hoc signatures can't have one.
if [ -n "$IDENTITY" ]; then SIGN=(--sign "$IDENTITY" --timestamp); else SIGN=(--sign - --timestamp=none); fi

# Inside out: nested code first, then the app (whose seal covers the resources). --deep is avoided:
# it signs everything alike and skips the order and options each piece needs.
# The hardened runtime (--options runtime) keeps other code out of NotchApp, which holds strong
# permissions (Accessibility, Screen Recording): no injected libraries (DYLD_*), no unsigned code,
# no debugger attaching. The entitlements list the protected resources it may ask for.
codesign --force --options runtime "${SIGN[@]}" "$APP/Contents/Resources/MediaAdapter.dylib"
codesign --force --options runtime "${SIGN[@]}" --identifier "$BUNDLE_ID.notch" "$APP/Contents/MacOS/notch"
find "$APP/Contents/Resources" -name "*.dylib" ! -name MediaAdapter.dylib -exec codesign --force --options runtime "${SIGN[@]}" {} \;
ENTITLEMENTS=Resources/NotchApp.entitlements
# A Developer ID build gets the same profile and iCloud environment as a release, so it's the same
# app to macOS and to the iPhone (ICLOUD_PROFILE= with nothing after it turns this off).
DEVID_PROFILE="$HOME/Library/Developer/NotchApp/NotchApp_DeveloperID.provisionprofile"
if [ -z "${ICLOUD_PROFILE+set}" ] && [[ "$IDENTITY" == "Developer ID Application"* ]] && [ -f "$DEVID_PROFILE" ]; then
  ICLOUD_PROFILE="$DEVID_PROFILE"
  ICLOUD_ENV="${ICLOUD_ENV:-Production}"
fi
if [ -n "${ICLOUD_PROFILE:-}" ]; then
  # The profile names the team and the app ID; the entitlements must match it exactly.
  security cms -D -i "$ICLOUD_PROFILE" > build/profile.plist
  TEAM=$(/usr/libexec/PlistBuddy -c "Print :TeamIdentifier:0" build/profile.plist)
  ENV="${ICLOUD_ENV:-Development}"; [ "$PUBLIC" = "1" ] && ENV="${ICLOUD_ENV:-Production}"
  cp "$ICLOUD_PROFILE" "$APP/Contents/embedded.provisionprofile"
  ENTITLEMENTS=build/NotchApp-icloud.entitlements
  cp Resources/NotchApp.entitlements "$ENTITLEMENTS"
  pb() { /usr/libexec/PlistBuddy -c "$1" "$ENTITLEMENTS" >/dev/null; }
  pb "Add :com.apple.application-identifier string $TEAM.$BUNDLE_ID"
  pb "Add :com.apple.developer.team-identifier string $TEAM"
  pb "Add :com.apple.developer.icloud-services array"
  pb "Add :com.apple.developer.icloud-services:0 string CloudKit"
  pb "Add :com.apple.developer.icloud-container-identifiers array"
  pb "Add :com.apple.developer.icloud-container-identifiers:0 string ${ICLOUD_CONTAINER:-iCloud.com.notchapp.NotchApp}"
  pb "Add :com.apple.developer.icloud-container-environment string $ENV"
  # Push follows the profile, not the CloudKit environment: a development profile only allows
  # development push, a Developer ID one production. CloudKit's pushes only arrive when this
  # matches the iCloud environment (Production with a Developer ID profile).
  APS=$(/usr/libexec/PlistBuddy -c "Print :Entitlements:com.apple.developer.aps-environment" build/profile.plist 2>/dev/null || echo development)
  pb "Add :com.apple.developer.aps-environment string $APS"
  echo "  iCloud: $ENV, push: $APS, team $TEAM"
fi
codesign --force --options runtime "${SIGN[@]}" --entitlements "$ENTITLEMENTS" "$APP"
if ! codesign --verify --strict --deep "$APP" 2>build/codesign-verify.log; then
  cat build/codesign-verify.log; echo "✗ The signature doesn't verify"; exit 1
fi
[ -n "$IDENTITY" ] && echo "  signed as $IDENTITY" || echo "  ad-hoc (permissions will reset on each build)"
[ "$PUBLIC" = "1" ] && echo "  public build: debug hooks left out" || true
echo "✓ Built $APP"
# The build folder's copy shares the installed app's bundle ID: keep macOS from treating it as an
# installed app (links, Spotlight, System Settings' app pickers would find two NotchApps).
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP" 2>/dev/null || true

if [ "${1:-}" = "install" ]; then
  pkill -x "$APP_NAME" 2>/dev/null || true
  sleep 0.5
  rm -rf "/Applications/$APP_NAME.app"
  cp -R "$APP" /Applications/
  open "/Applications/$APP_NAME.app"
  echo "✓ Installed to /Applications and launched"
fi
