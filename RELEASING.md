# Releasing NotchApp

## Every release

1. Commit, then push the branch (`release.sh` refuses a commit that isn't on GitHub yet).
2. With a debug build running, check Home against the snapshot baseline (`release.sh` does this when
   `.build/homeshots/baseline` exists; `SKIP_SHOTS=1` skips it).
3. Run:

   ```bash
   NOTARY_PROFILE=notchapp scripts/release.sh 1.13.0 "Headline the notch shows
   - details for the release page"
   ```

   It runs the tests, builds a **public** copy (no debug hooks, `PUBLIC=1`), notarizes and staples it,
   makes `NotchApp-<version>.dmg` (for people) and `NotchApp-<version>.zip` (what the updater installs),
   keeps the dSYMs in `~/Library/Developer/NotchApp/dSYMs/<version>`, tags `v<version>` and publishes
   the GitHub release.

4. A version with a suffix (`1.13.0-beta.1`) is published as a prerelease and is only offered to
   people who ticked **Get beta updates** in Settings › About.

## One-time setup: Developer ID and notarization

1. Join the Apple Developer Program and create a **Developer ID Application** certificate
   (Xcode › Settings › Accounts › Manage Certificates, or developer.apple.com). Install it in the
   login Keychain.
2. Make an app-specific password at account.apple.com, then store notarization credentials:

   ```bash
   xcrun notarytool store-credentials notchapp --apple-id <you@example.com> --team-id <NEWTEAMID>
   ```

3. Until then, `ALLOW_DEV_SIGNING=1 scripts/release.sh …` still releases with the Apple Development
   certificate (not notarized: Gatekeeper on other Macs blocks it).

## Moving existing users to the new signing team (do this first)

Copies of NotchApp only install updates signed by **their own team**. Releases up to 1.12.1 are
signed by the Apple Development team `9SQM8226ZH`; a Developer ID certificate almost certainly has a
different team ID. Without a bridge, every existing copy would refuse the first Developer ID release
("The download is signed by someone else").

1. Find the new team ID (the 10 characters in the certificate's name, or developer.apple.com › Membership).
2. Publish a **bridge release** signed the old way that also trusts the new team:

   ```bash
   ALLOW_DEV_SIGNING=1 TRUSTED_TEAMS=<NEWTEAMID> scripts/release.sh 1.13.0 "…"
   ```

3. Give people time to update (a week or two: the updater checks daily).
4. Release normally with the Developer ID certificate. Copies of the bridge release accept it.
   Anyone who skipped the bridge downloads the new version from the release page once.
5. Expect one Keychain prompt per saved secret on the first launch under the new team ("NotchApp wants
   to use … in your keychain": the data key, AI keys, developer tokens). Items trust the team that made
   them; **Always Allow** settles it for good. NotchApp keeps working while a prompt is up: sealed data
   (clipboard history, chats, transcripts) loads once it's answered, and nothing is overwritten if it's denied.

## When a macOS update breaks a feature

`remote/switches.json` turns features off remotely, read by every copy once a day (and at launch from
the last copy it read). Features: `glass`, `nowPlaying`, `notificationMirror`, `lockScreenPlayer`,
`braveSearch`, `duckDuckGoSearch`, `bingSearch`. Ranges are optional:

```json
{ "off": [ { "feature": "glass", "macOS": ">=27.4", "app": "<=1.13.0", "note": "backdrop crash on 27.4" } ] }
```

Commit and push to `main`; it applies within a day. Remove the rule once a fixed version ships.

## Reading a crash report from someone else

Reports name the build's UUID. With the release's dSYM kept (step 3 above), symbolicate with:

```bash
atos -o ~/Library/Developer/NotchApp/dSYMs/<version>/NotchApp.app.dSYM/Contents/Resources/DWARF/NotchApp \
     -arch arm64 -l <load address> <addresses…>
```

## Before the first public release

- Pick a licence for the repository (or make it private and publish releases from a separate public
  repository: the updater reads `NotchAppReleasesRepo` from Info.plist, defaulting to this repo).
- Check the name and bundle ID against existing trademarks, and get the matching domain.
- If NotchApp is sold, Open-Meteo's free API is for non-commercial use: subscribe to its commercial plan.
- Publish PRIVACY.md where the download page links to it.
