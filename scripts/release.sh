#!/bin/bash
# Publishes a NotchApp release the app's updater picks up (Settings → About, and a daily check).
#   scripts/release.sh 1.13.0 "What's new, first line shows in the notch"
#   scripts/release.sh 1.13.0-beta.1 "…"     a prerelease: only offered to "Get beta updates"
# Builds a public copy (no debug hooks) with that version, notarizes it when it can, and creates
# GitHub release v<version> with the zip (what the updater installs) and a disk image (for people).
#
# Environment:
#   NOTARY_PROFILE   a notarytool keychain profile (xcrun notarytool store-credentials <name> …).
#                    With a Developer ID certificate and this set, the app and disk image are
#                    notarized and stapled; without it the release says it isn't notarized.
#   TRUSTED_TEAMS    passed to build.sh: other team IDs this release accepts updates from.
#   ICLOUD_PROFILE   the Developer ID provisioning profile (default ~/Library/Developer/NotchApp/
#                    NotchApp_DeveloperID.provisionprofile): iCloud sync and push in the release.
#   ALLOW_DEV_SIGNING=1  release with an Apple Development certificate (no Developer ID).
#   SKIP_SHOTS=1     skip the Home snapshot check.
# See RELEASING.md.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:?usage: scripts/release.sh <version> [notes]}"
NOTES="${2:-NotchApp $VERSION}"
REPO="danielrabnovich/NotchApp"
# Builds count up with each release, from the tags so far.
BUILD=$(( $(git tag -l 'v*' | wc -l) + 2 ))
PRERELEASE=()
[[ "$VERSION" == *-* ]] && PRERELEASE=(--prerelease)

if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$ ]]; then echo "✗ Version must look like 1.13.0 or 1.13.0-beta.1"; exit 1; fi
if git rev-parse "v$VERSION" >/dev/null 2>&1; then echo "✗ v$VERSION already exists"; exit 1; fi
if [ -n "$(git status --porcelain)" ]; then echo "✗ Commit or stash your changes first"; exit 1; fi
# The tag is pushed on its own: the commit it names must already be on GitHub.
git fetch -q origin
if ! git merge-base --is-ancestor HEAD "origin/$(git rev-parse --abbrev-ref HEAD)" 2>/dev/null; then
  echo "✗ Push this branch first (the release's commit isn't on GitHub yet)"; exit 1
fi

# macOS hides the notary login while the screen is locked, and notarizing comes after the tests and the
# build: find out now. (A login that looks missing is almost always this; don't store it again.)
if [ -n "${NOTARY_PROFILE:-}" ]; then
  if [ "$(ioreg -n Root -d1 -a | plutil -extract IOConsoleLocked raw - 2>/dev/null)" = "true" ]; then
    echo "✗ The screen is locked, so notarizing can't sign in. Unlock the Mac, keep it unlocked, and run this again"; exit 1
  fi
  if ! xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" >/dev/null 2>&1; then
    echo "✗ Can't sign in to Apple's notary service with \"$NOTARY_PROFILE\" (offline, or the login isn't stored):"
    echo "  xcrun notarytool history --keychain-profile $NOTARY_PROFILE"; exit 1
  fi
fi

# Home's snapshots against the baseline, when there is one and a debug-enabled NotchApp runs
# (normally this build, swapped in). SKIP_SHOTS=1 skips it.
if [ "${SKIP_SHOTS:-}" != "1" ] && [ -d .build/homeshots/baseline ]; then
  if scripts/homeshots.sh check; then
    echo "✓ Home snapshots match the baseline"
  else
    read -r -p "Home snapshots changed (see .build/homeshots/diffs). Release anyway? [y/N] " answer
    [ "$answer" = "y" ] || exit 1
  fi
elif [ "${SKIP_SHOTS:-}" != "1" ]; then
  echo "! No Home snapshot baseline: scripts/homeshots.sh baseline on a good build to start checking"
fi

echo "▸ Testing…"
swift test -q > build/release-tests.log 2>&1 || { tail -30 build/release-tests.log; echo "✗ Tests failed"; exit 1; }

# The Developer ID profile turns on iCloud (Mac ↔ iPhone sync) and push in the public build.
PROFILE="${ICLOUD_PROFILE:-$HOME/Library/Developer/NotchApp/NotchApp_DeveloperID.provisionprofile}"
if [ -f "$PROFILE" ]; then
  ICLOUD_PROFILE="$PROFILE" PUBLIC=1 VERSION="$VERSION" BUILD="$BUILD" ./build.sh
else
  echo "! No Developer ID profile at $PROFILE: this release has no iPhone sync"
  PUBLIC=1 VERSION="$VERSION" BUILD="$BUILD" ./build.sh
fi
APP="build/NotchApp.app"
ZIP="build/NotchApp-$VERSION.zip"
DMG="build/NotchApp-$VERSION.dmg"
rm -f "$ZIP" "$DMG"

# Read once into a variable: piping codesign into grep -q under pipefail fails the pipe (grep
# stops reading early), which once made a Developer ID build look unsigned and go out un-notarized.
SIGNER=$(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=\(Developer ID Application.*\)/\1/p')
SIGNER="${SIGNER%%$'\n'*}"
DEVID=0
[ -n "$SIGNER" ] && DEVID=1
if [ "$DEVID" = "1" ] && [ -z "${NOTARY_PROFILE:-}" ]; then
  echo "✗ Developer ID build but no NOTARY_PROFILE: set it (the stored profile is \"notchapp\")"; exit 1
fi
NOTARIZED=0
if [ "$DEVID" = "1" ] && [ -n "${NOTARY_PROFILE:-}" ]; then
  echo "▸ Notarizing the app…"
  ditto -c -k --keepParent "$APP" "$ZIP"
  xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait --timeout 30m | tee build/notary-app.log
  grep -q "status: Accepted" build/notary-app.log || { echo "✗ Notarization failed (xcrun notarytool log <id> --keychain-profile $NOTARY_PROFILE)"; exit 1; }
  xcrun stapler staple "$APP"
  NOTARIZED=1
fi
# The zip the updater installs: zipped again after stapling, so the ticket travels with it.
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"

echo "▸ Making the disk image…"
STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "NotchApp" -srcfolder "$STAGE" -ov -format UDZO -fs HFS+ "$DMG"
rm -rf "$STAGE"
if [ "$DEVID" = "1" ]; then
  codesign --force --timestamp --sign "$SIGNER" "$DMG"
fi
if [ "$NOTARIZED" = "1" ]; then
  echo "▸ Notarizing the disk image…"
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait --timeout 30m | tee build/notary-dmg.log
  grep -q "status: Accepted" build/notary-dmg.log || { echo "✗ Disk image notarization failed"; exit 1; }
  xcrun stapler staple "$DMG"
  spctl --assess --type execute "$APP" && echo "✓ Gatekeeper accepts the app"
fi

# Each release's debug symbols, where Spotlight (and so atos, Xcode and symbolicatecrash) finds
# them by UUID: crash reports from other Macs can then be read.
DSYMS="$HOME/Library/Developer/NotchApp/dSYMs/$VERSION"
mkdir -p "$DSYMS"
cp -R build/NotchApp.app.dSYM build/notch.dSYM "$DSYMS/" 2>/dev/null || echo "! No dSYM to keep"
echo "  dSYMs kept in $DSYMS"

git tag "v$VERSION"
git push origin "v$VERSION"
gh release create "v$VERSION" "$ZIP" "$DMG" -R "$REPO" --title "NotchApp $VERSION" --notes "$NOTES" ${PRERELEASE[@]+"${PRERELEASE[@]}"}
echo "✓ Released NotchApp $VERSION (build $BUILD)$([ "$NOTARIZED" = "1" ] && echo ", notarized" || echo ", NOT notarized")"
