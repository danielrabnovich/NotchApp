# NotchApp for iPhone: plan

Started 2026-12-01 on branch `ios` (local, not pushed yet). This is the working plan: what exists,
what to do the day the paid Apple account is active, how sync works, and what comes after.

## Where it lives

In this repo, not a separate one:

- `Packages/NotchSync`: a Swift package both apps build. It holds what syncs, how it's written to
  iCloud, and the sync engine. The two apps must agree on that byte for byte, and one package in
  one repo makes that hard to get wrong: a change to a record shows up in both builds and both CI
  jobs at once.
- `iOS/`: the iPhone app. `project.yml` is the project (XcodeGen). The `.xcodeproj` is generated
  and not committed: `brew install xcodegen && cd iOS && xcodegen && open NotchApp.xcodeproj`.
  - `NotchApp/`: the app. `Widgets/`: widgets and the control. `Share/`: the share extension.
  - `Shared/`: compiled into all three: the App Group tasks file (`TaskFile`) and the App Intents.
  - Schemes: **NotchApp Local** (simulator, or before the paid account: signed locally, no iCloud,
    sync off via `LOCAL_ONLY`) and **NotchApp** (signed with the team: sync and push).

How widget and share-sheet edits reach the Mac: everything writes the one App Group file
(coordinated). The app compares that file with what sync last saw (`tasks-synced.json`) when it
opens and after its own edits, and sends the difference. That's the same approach as the Mac's
TaskStore. A tick made in a widget waits on the phone until the app opens, a CloudKit push wakes
it, or background refresh runs. A `BGAppRefreshTask` reconciles in the background too.
- The Mac app (`Sources/NotchApp`) depends on `Packages/NotchSync` through `Package.swift`.

**The repo is public.** Pushing this branch publishes the iPhone app's code too. If it should stay
private, it can move to its own private repo. It would then use `NotchSync` from this repo by tag
(SwiftPM can depend on a public repo), at the cost of releasing the two in lockstep by hand.
Decide before the first push.

## What's built (today)

| Piece | State |
|---|---|
| `NotchSync` package | Done, 11 tests. `SyncTask`, `SyncNote`, record format, conflict rules, `CloudSync` (CKSyncEngine) |
| iPhone app | Today (tasks), Note, Sync tabs. Liquid Glass add field that previews the due date as you type ("call mom 5pm"). Tap a task to edit title, note, due, done, delete |
| Widgets | Today on the Home Screen (small/medium/large, tick tasks off in place) and Lock Screen (rectangular, inline). A "New Task" control for Control Center, the Lock Screen and the Action button |
| Share sheet | "Add to Today" from Safari (page title + link) or any text, with due dates |
| Siri / Shortcuts | "Add a task in NotchApp": an App Shortcut, no setup |
| Shared due dates | `DueDates` in NotchSync: the Mac's parser, moved, so both read "by Friday" the same way |
| Mac: Tasks | Every save is compared with what sync last saw; changes and deletes go up. Changes from the phone are applied without bouncing back. A nudge alone isn't a change |
| Mac: Notes page | Syncs as the "scratchpad" note. Typing on both sides keeps both texts (see Conflicts) |
| Mac: switch | `MacSync` runs only when the app is signed with the iCloud capability, and while Settings › Tasks & Notes › Sync with iPhone is on (status and Sync Now there too). Turning it off and on offers everything again, so nothing changed meanwhile is missed. Today's builds are unchanged |
| `build.sh` | `ICLOUD_PROFILE=path/to.provisionprofile ./build.sh` embeds the profile and adds the iCloud entitlements (Development, or Production for `PUBLIC=1`) |
| CI | Runs the sync tests. New job builds the iPhone app unsigned. No-warnings check covers both |
| Icon | The Mac icon redrawn edge to edge for iOS. The notch slab sits where the Dynamic Island is |

Not tested against iCloud yet: that needs the paid account (CloudKit and push aren't available to free teams).

## Day one with the paid account

Status 2026-12-01: account active, team `9SQM8226ZH` (the same one builds already use, so no
`TRUSTED_TEAMS` bridge is needed). Xcode registered this Mac, the `com.notchapp.NotchApp` App ID
with iCloud, and the container `iCloud.com.notchapp.NotchApp`. Both IDs are ours. The Mac
development profile is at `~/Library/Developer/NotchApp/NotchApp_Dev.provisionprofile` (until
2027-12-01), and `ICLOUD_PROFILE=… ./build.sh` signs with it. iPhone profiles wait for a
registered iPhone (plug it in once, or add its UDID).

Later the same day:
- App Store Connect record "NotchApp Pocket" (bundle `com.notchapp.NotchApp.iOS`).
- `iOS/scripts/testflight.sh` uploads builds without a registered device. It archives unsigned,
  puts the entitlements back with an ad-hoc signature, and lets the export sign it for
  distribution through cloud signing.
- First build uploaded.
- Schema (Note, Task) created in Development by the Mac and deployed to Production.
- The Mac app on this Mac runs `ICLOUD_ENV=Production`, so it syncs with TestFlight builds, and
  its first Production sync and a delete both went through.

Do these in order. Step 2 can change bundle IDs, which is far easier before anything ships.

1. **Team ID.** After enrolling, look at developer.apple.com › Membership. If it isn't `9SQM8226ZH`
   (the one builds are signed with now), then:
   - Update `DEVELOPMENT_TEAM` in `iOS/project.yml`.
   - Before any Mac release is signed with the new team, ship one more release from the old team
     with `TRUSTED_TEAMS="<new team>"`. The updater only installs zips signed by a team it trusts,
     so without that bridge every installed copy stops updating. See RELEASING.md.
2. **Register the App IDs** (Certificates, Identifiers & Profiles › Identifiers):
   - `com.notchapp.NotchApp` (the Mac app's existing ID) and `com.notchapp.NotchApp.iOS`.
   - If `com.notchapp.NotchApp` is taken by someone else, stop and decide. The Mac app can't use
     iCloud under an ID it can't register, and changing the Mac bundle ID moves its settings,
     Keychain item (DataVault key) and privacy grants. That would be a migration of its own.
   - Enable **iCloud (CloudKit)** and **Push Notifications** on both.
3. **The iCloud container** `iCloud.com.notchapp.NotchApp` (Identifiers › iCloud Containers).
   Assign it to both App IDs. Container IDs are global too; if it's taken, change `containerID` in
   `MacSync.swift` and `SyncCenter.swift`, `ICLOUD_CONTAINER` for build.sh, and the entitlements
   in `project.yml`.
4. **Certificates:** Apple Development (Xcode makes it), and **Developer ID Application** for the
   Mac releases. With it and a notary profile (`xcrun notarytool store-credentials notchapp …`),
   `scripts/release.sh` notarizes on its own (`NOTARY_PROFILE=notchapp`), and `ALLOW_DEV_SIGNING`
   is no longer needed.
5. **Mac profile:** Profiles › + › macOS App Development, App ID `com.notchapp.NotchApp`, this
   Mac's certificate and device. Download it to `~/Library/Developer/NotchApp/` (outside the repo),
   then `ICLOUD_PROFILE=~/Library/Developer/NotchApp/NotchApp_Dev.provisionprofile ./build.sh install`.
   For releases, a **Developer ID** profile with the same capabilities (`PUBLIC=1` picks Production).
6. **iPhone:** `cd iOS && xcodegen && open NotchApp.xcodeproj`, choose the phone, Run. Automatic
   signing makes the profile. The phone needs Developer Mode on (Settings › Privacy & Security).
7. **First sync test** (both in the Development environment, which is what dev profiles use):
   - Add a task on the Mac; it appears on the phone within seconds (push) or on pull to refresh.
   - Tick it on the phone; the notch shows it done.
   - Type in Notes on both while one is offline, reconnect: both texts are kept.
   - Delete on one, gone on the other. Midnight prune agrees on both.
   - Airplane mode, edit, back online: it catches up.
   - Sign out of iCloud on the phone: the Sync tab says so, and data stays on the phone.
   - CloudKit Console (icloud.developer.apple.com): records are there; open one and check that
     `payload` is marked encrypted.
8. **Before TestFlight or a Mac release with sync:** CloudKit Console › Deploy Schema Changes to
   Production. Release Mac builds and TestFlight builds talk to Production, which has no record
   types until then.

## Field notes

- 2026-12-01, first TestFlight test: tasks added on the phone reached iCloud, but the Mac never
  fetched them. A dev-signed Mac talking to Production gets no pushes, and CKSyncEngine's plain
  `fetchChanges()` then answers "nothing new" from its own records without asking the server.
  `syncNow()` now fetches our zone by name, and the Mac also checks at launch, every two minutes
  and after waking. Release Macs (Developer ID, production push) get pushes too.
- `notchdebug cloudcheck` (debug builds) reads the zone straight from iCloud, past the engine.
- Apple rejects "Mac" in App Intent descriptions (ITMS-90626); keep Apple product names out of
  intent titles, descriptions, phrases and dialogs.

## How sync works

- **Transport:** CloudKit, the private database of the person's iCloud account, one zone called
  `NotchApp`. Driven by `CKSyncEngine` (macOS 14 / iOS 17+), which handles batching, retries,
  offline queues, push subscriptions and account changes. No server of ours, now or for this.
- **Records:** one record type per kind (`Task`, `Note`), named `<Kind>.<id>`. The whole value is
  JSON in one **encrypted field** `payload`, plus a plain `schema` number. Encrypted fields are end
  to end: the keys live in iCloud Keychain, so Apple stores ciphertext. That keeps the DataVault
  promise. The DataVault key itself never leaves the Mac (`ThisDeviceOnly`); data is re-sealed
  locally on arrival.
- **Adding a field:** give it a default in Swift. Older builds ignore it. A change older builds
  can't read raises `RecordCodec.schema`, and they skip such records instead of misreading them.
- **Conflicts:** CKSyncEngine reports `serverRecordChanged` when another device saved first. The
  value's own `merge` decides:
  - Tasks: the side changed last wins (each edit stamps `modified`).
  - The note: the newer text wins and the older one is kept below it, unless one already contains
    the other. Typing is never thrown away; a deletion can come back, which is the safer failure.
  - The merge goes back up only when it differs from the server's copy, so devices settle
    instead of ping-ponging. Dates are encoded exactly for the same reason (a test covers it).
- **Echo:** changes that arrive from sync are applied through `applyFromSync`/`store`, which don't
  report back to sync.
- **What's kept locally for sync:** the engine's state and each record's change tag (`sync.json`;
  on the Mac sealed by DataVault, on iPhone protected until first unlock so pushes can be handled
  in a locked pocket).
- **Account changes:** sign-out keeps local data and stops. Switching accounts forgets the old
  account's tags and offers this device's data to the new one. If the person deletes NotchApp's
  data in iCloud settings, nothing is re-uploaded until something changes. A reset iCloud Keychain
  re-uploads everything under the new keys.

What never syncs: Recall (screen history stays on the Mac), call audio, the DataVault key, API keys
(Brave, cloud models), anything permission-related.

## NP's design

The user turned down a notch costume for the phone (2026-12-01: "don't just make it look like a
notch, look at Droppy's companion app"). Droppy for iPhone is a plain iOS 26 app: tabs, light and
dark, a grid of tools, things you do on the Mac. NP now follows that:

- Native `TabView` with Liquid Glass: Mac, Today, Note, and Ask in iOS's search tab (on the
  right). Light and dark follow the phone.
- Mac tab: the Mac card on the icon's gradient (battery, what's playing), glass buttons that act
  on the Mac (play/pause, next, Keep Awake, 25-minute timer), agent cards, today's usage.
- Debug builds take `-NPTab mac|today|note|ask` to open on a tab (screenshots).
- Debug builds also take `-NPDemo YES` (made-up data, in memory only, never written or synced) and
  `-NPOpen clipboard|settings|thread|bottom` to open a screen, for screenshots.

### One design system (2026-12-01)

`Views/Theme.swift` holds every piece; tabs only arrange them:
- `PageTitle`: every tab opens with the notch calendar's heavy title (the month, the Mac's name,
  Note, Ask) and a round glass button or ring on the right. No navigation bars on the tabs.
- `Header` over a `Panel` (one card) or a `RowGroup` (rows with hairlines, `TileRow` for tile +
  title + line). `GlyphTile` colours are named in `NP` (music, clipboard, chat…), one per kind.
- `.pressable` on tappable cards, `Haptics` named by what happened (tap, send, select, success,
  remove), `HoldToConfirm` for what can't be undone (Stop Agents), `Toast` with Undo.
- Hold anything for its menu: tasks (done, edit, due presets, copy, share, delete, with a preview
  card), now playing, agents, clips, conversations, answers, sources, files.
- Today: tap a week day to see what's due then and add tasks for it; due chips over the field
  while typing (`DuePreset`, also in the hold menu and the editor); Clear for done tasks; undo.
- Mac: Keep Awake and Focus remember what was sent (second tap undoes it, Focus counts down);
  finished agents fold into one compact list; a waiting agent is outlined in "now" orange.
- Note: word count, menu with Make Tasks from Note (Ramble's review, seeded), Copy, Share, Clear
  with undo.

### Same as the notch (2026-12-01, pass 4)

Feedback was that the app was still inconsistent with NotchApp on the Mac and had gaps. This pass
brings over the Mac Home's own pieces:
- **Today is the notch's calendar.** The days roll on from yesterday, as the Mac's do. Today is in
  red and the weekend is brighter. A new month's name sits over its 1st. Each day's dots are its
  calendars' colours, plus orange when a task is due that day.
  - Events come from this iPhone's EventKit (`CalendarStore`, read only on the phone). They're
    drawn as the Mac draws them: a bar in the calendar's colour, the place or the times, and
    "Now" or "in 25 min" in that colour.
  - A Join button appears for video calls (`MeetingLink`, the Mac's patterns), from 15 minutes
    before until the call ends. Birthdays head the day.
  - Holding an event offers Open in Calendar, Join, Copy Call Link and Copy.
- **Weather** sits in the title row, as on the Mac: the sky, the temperature in its colour, and
  high/low. Tapping it shows the hours (the Mac's headline "Rain from 19:00", then the next six
  hours with the chance of rain).
  - `WeatherStore` asks Open-Meteo, like the Mac. It uses approximate location only
    (`NSLocationDefaultAccuracyReduced`), rounded to 2 decimals before sending, and caches the
    forecast for 30 minutes.
  - On a light page the multicolour symbols lose their white clouds, so `WeatherSymbol` draws them
    in the sky's colour there.
- A one-time card on Today asks for both permissions ("Your day, as the notch shows it"). Turning
  it down hides it for good.
- **Shared with the Mac (NotchDesign):**
  - `BrandMark`: the agents' real logos, which the Mac's `AgentMark` now wraps. The phone's
    `AgentTile` replaces the SF Symbol stand-ins.
  - `WeatherLook`: the codes, symbols and temperature colours. The Mac's `WeatherReport` forwards
    to it.
- **Album art:** `SyncMac.Playing.artwork` is a 120 px JPEG that `MacPresence` makes once per cover.
  Now Playing is laid out like the notch's player, with the cover on the left. The level indicator
  takes the cover's colour.
- **Colours** follow the Mac's Tints.swift: links blue, files cyan, clipboard purple, notes yellow,
  timers orange, Keep Awake teal, media pink.
- Demo (`-NPDemo YES`) adds events, a forecast and a cover. `-showForecast YES` opens the hours.

## Clipboard, chats, Recall (2026-12-01)

- `SyncClip`: the Mac's clipboard history, texts and links only (latest 40, 20k characters each).
  The Mac tab shows the latest three; the full list copies to the iPhone on tap. Paste & Send
  (iOS's PasteButton, no prompt) puts the iPhone's clipboard on the Mac's (`setClipboard` command).
- `SyncChat`: the Mac's chat window conversations (latest 30). They're in Ask, readable, and a
  follow-up asked from the phone carries the Mac conversation on: the Mac seeds the context from
  its saved chat.
- Recall from the phone is a request ("recall …") answered by the Mac's Search. The screen history
  never syncs. Off unless "Let iPhone search Recall" is on.
- Mac switches in Settings › Tasks & Notes: Clipboard history on iPhone and Chats on iPhone (both
  on), Let iPhone search Recall (off). `MacLibrary` publishes, at most every 2 s.
- Fix: the phone now pulls every 2 s while a request waits (`watchForAnswers`), because it got no
  push for replies, so answers showed only on reopening.

## The Duo (2026-12-01)

One drawing for both apps: `DuoIndicator` in `Packages/NotchSync/Sources/NotchDesign`. It copies
the Duo status indicator in Droppy's iPhone app, matched pixel by pixel against its screenshot
(`iOS/scripts/duo-check`): an arc open at the bottom, a bolt in a concave cut-out while charging,
four dots on the ring's own circle.

What a Duo shows is a `DuoState` (NotchSync): ring level and meaning, bolt, connection and Wi-Fi
bars, volume dots. `DuoFace` (NotchDesign) draws a state. NotchApp's Duo Glance computes the Mac's
state (`DuoGlyph.current`) and draws it, keeping the plug-in sweep, the headphones moment and
scroll-to-change-volume. MacPresence sends the same state in `SyncMac.duo`, rounded to what's
visible (charge in 5% steps, CPU in quarters), and NP's Mac header draws it with the same face.
The two are one picture of the Mac.

## Asking the Mac (2026-12-01)

The phone writes a `SyncRequest`; the Mac (`PhoneRequests`) answers with a `SyncReply` written as
it works.
- **Ask** goes through NotchApp's Search (`AssistantStore.runForChat`, with
  `allowScreen: false`), with follow-ups in a conversation.
- **Agent** starts a Guide agent. Its steps, its `result.md` and the files it made come back.
- **Command** is a fixed list: music, Keep Awake, the timer, stopping agents.

Safeguards: "Let iPhone ask this Mac" (Settings › Tasks & Notes, on by default); requests older
than 15 minutes are answered "didn't run it"; nothing about the screen; agents keep their fixed
tools and never get permission answers. To avoid waiting for the Mac's 2-minute check, the
phone sends a contentless Bonjour nudge (`_notchsync._tcp`, `SyncNudge`/`MacNudge`) on the same
network. Developer ID (production push) fixes it everywhere. `notchdebug phoneask <text>` fakes
a phone request (use questions with no personal data).

## Guide from iPhone (started 2026-12-02)

Ask from the phone for something to be done on the Mac ("download an App Store Connect API key"),
and Guide does it on the Mac's screen one step at a time. Each step comes to the phone as a picture
of the screen with the control outlined and a sentence ("Click Integrations at the top"); it runs
only when you tap **Do It**. Guide hands back what only you should do (signing in, passwords and
codes, payment, system permission prompts) and asks when it needs to know something.

**How a run goes**
1. The phone sends a `SyncRequest` with mode `.guide` and the goal as its text.
2. The Mac (`GuideRemote`) looks at the screen (`GuideScene`: numbered controls, the front window's
   text, a picture), asks Guide's model for exactly one next action, and outlines its target on the
   picture.
3. It writes a `SyncReply` with a `GuideStep` (the action, the sentence, the picture, the steps so
   far) and `awaiting = true`, then checks iCloud every few seconds for the answer.
4. The phone shows the step. Your answer goes back as a `.command` request, `guideAnswer`, whose
   text is a `GuideAnswer`: Do It, Do the Safe Steps, Skip, I'll Do This One, Say Something Else,
   or Stop.
5. The Mac does it (an Accessibility press where it can, else a click; typing; a shortcut; a scroll;
   opening a page or an app), waits for the screen to settle, and looks again. Up to 40 steps.

**Actions** (the model's tags): `[CLICK:#12]`, `[CLICK:x,y:label]` (models that see),
`[CLICK:#12:command]` (keys held), `[DOUBLECLICK:#12]`, `[RIGHTCLICK:#12]`, `[DRAG:#3:#9]` (either
end may be `x,y`), `[TYPE:#12:text]`, `[TYPE:x,y:text]`, `[TYPE:text]` (where the cursor is; `\n`
for a new line), `[KEY:command+l]`, `[SCROLL:#12:down]`, `[OPEN:https://…]` or `[OPEN:App]`,
`[WAIT]`, `[ASK:question]`, `[HANDOFF:what you need to do]`, `[DONE:what was done]`.
Files (`GuideFiles`): `[FIND:~/Downloads:*.pdf:7d]` (read-only, doesn't ask; the listing with dates
goes back to the model), `[MKDIR:…]`, `[MOVE:folder:a|b]`, `[COPY:…]`, `[RENAME:path:name]`,
`[TRASH:a|b]` (to the Trash, never deleted). Home folder only, never ~/Library, never over an existing
file; the Trash and more than 10 files at once are red. No general shell command, by choice.
Clicking into a field, waiting, scrolling and right-clicking don't ask. A finished run's thread
takes a follow-up ("now move it to the Desktop"); the Mac keeps what earlier runs in the
conversation did and gives it to the model.

**Safety**
- Off until **Let iPhone use Guide on this Mac** is on (Settings › Tasks & Notes, under Let iPhone ask this Mac). The picture of the screen
  goes only through your own iCloud, end-to-end encrypted, like everything else NotchApp syncs.
- Every action waits for your OK unless you chose **Do the Safe Steps**, which never covers a step
  that types, or presses anything on Guide's never-press list (delete, buy, send, sign out…).
  Those always ask, in red, and the phone asks for Face ID first.
- Never types into a password field (macOS marks them): that becomes a hand-off. The model is told
  never to type passwords, codes or card numbers.
- A locked Mac is a hand-off ("Unlock it, then tap I've Done It"): macOS lets nothing type into
  the lock screen. Stops after 15 minutes without an answer, when you tap Stop, or when someone at
  the Mac presses Escape. The pointer on the Mac shows each proposed target.
- Testing on the Mac without the phone: debug hooks `remote <goal>` and `remoteanswer <decision>`;
  each step's picture is written beside the debug log as guide-step-N.jpg.
- This is separate from agent permission prompts (Claude Code's own "may I run this?"), which the
  phone still never answers: that came from Claude Code's safety check, not from a design rule here.

**Speed**: on the same Wi‑Fi the phone nudges the Mac at once; elsewhere the Mac polls every 3 s
while it waits for an answer, and the phone polls every 2 s while a run is live.

**Built 2026-12-02 (second pass)**
- Answer from the notification: each step's notification carries the picture and Do It, Skip and
  Stop (a question: Answer with a text field; a hand-off: I've Done It). They need the phone
  unlocked. A risky step offers Review and Do It…, which opens the run and asks for Face ID.
  `AskStore.answeredStep` keeps the app and the notification from answering the same step twice.
- Live view: after each action the Mac sends the screen as it is now, before the model works out
  the next step.
- Point Somewhere Else… (the step's … menu): tap the spot on the full-size picture; the answer is
  `GuideAnswer.here` with the spot as fractions of the picture, and the Mac does the same action
  there (types there for a typing step).
- Continue on iPhone: hovering Guide's strip under the notch during a walkthrough (or its context
  menu) hands the goal and the steps so far to a phone-approved run. The Mac writes the request
  itself (`PhoneRequests.handToPhone`); the phone shows it as a Guide thread.
- Debug hooks: `remoteanswer here 0.5 0.4`, `tophone <goal>`.

**Built 2026-12-03: Wake Mac**
- The Mac publishes how to wake it (`SyncMac.wake`, `WakeInfo`): its home address and prefix (from
  the first active `en*` port with a private IPv4, not the default route a VPN takes), the hardware
  address in use (only when macOS shows it: a Wi‑Fi address reads 02:00:00:00:00:00 without
  Location Services, and then no magic packet is sent), the ports a sleep proxy keeps (NotchApp's
  nudge listener, SSH, Screen Sharing), Wake for network access on power and battery (`pmset -g
  custom`), and the Bonjour Sleep Proxies seen (`_sleep-proxy._udp`).
- Going to sleep, it marks itself asleep and holds sleep up to 8 s so that reaches iCloud
  (`IORegisterForSystemPower`); on wake the mark clears.
- iPhone: an Asleep card on the Mac tab (night sky, Wake Mac; a sunrise while waking), a Wake Mac
  card in the controls (for a Mac that slept without saying so), Waking Your Mac (a checklist from
  what the Mac reported, and the route home), and a Wake My Computer App Intent ("Wake my
  computer with NotchApp", Shortcuts, Action button). Siri's metadata can't say "Mac" (ITMS-90626).
- How (`MacWaker`): connects to the Mac's services by Bonjour and by address, again and again for
  45 s, plus a magic packet. A sleep proxy (Apple TV, HomePod) wakes the Mac on such a connection
  and never completes it, so a completed connection means the Mac itself answered. Away from home
  this works only with a route to the home network: Tailscale on the Apple TV as a subnet router.
  A MacBook wakes from the network only on power.
- Tested: the card, waking a Mac that answers (the simulator knocks on this Mac's SSH), the help
  sheet. Waking a Mac that's really asleep needs a real phone.

## Roadmap

Each phase ends in something usable on TestFlight.

### Phase 1: Tasks and Note, properly (first TestFlight)
Done:
- Mac: Sync with iPhone in Settings › Tasks & Notes (status, Sync Now, off and on).
- Shared due dates; tap to edit; widgets; share sheet (Add to Today or Add to Note); New Task
  control; Siri.
- Background refresh (`BGAppRefreshTask`, about every 15 minutes at the system's discretion):
  widget ticks and share-sheet adds reach the Mac without opening the app.
- Runs in the simulator (Local scheme), App Group included.

- Delete iCloud Data (Mac, Settings › Tasks & Notes, under the status): puts a stop record in a
  zone of its own ("Control", an "Item" with no payload, so no schema deploy), then deletes the data
  zone. Other devices see the zone go, find the stop, and stop rather than re-upload; each keeps its
  copy. Turning Sync with iPhone on again on the Mac takes the stop down (`start(resume:)`), and the
  phone starts again the next time it's opened. Not tried against real data yet.

Left:
- Day one, step 2 also registers `group.com.notchapp.NotchApp` (App Groups) and the extensions'
  App IDs (`.iOS.Widgets`, `.iOS.Share`); automatic signing does it once the team can.

### Phase 2: Agents in your pocket (first version done 2026-12-01)
Built:
- The Mac publishes its sessions (`MacPresence`): working, waiting, and idle in the last half
  hour, at most 12, only when something visible changes.
- NP's Mac tab lists them.
- A local notification fires when one starts waiting.
- A Live Activity in the Dynamic Island and on the Lock Screen runs while agents work.
- New kinds share the record type "Item", so they need no more schema deploys.

Left: push-to-start (a relay) so the Live Activity starts with the app closed; a richer island.

Original plan:
The notch's best trick, on the phone: Claude Code (and Codex, OpenCode) sessions running on the
Mac, and when one is **waiting for you**.
- New kind `AgentSession` (tool, title, folder name, state, last words), written by the Mac when a
  session starts waiting or finishes. Not on every token: at most every few seconds per session.
- iPhone: a list of sessions, plus a **Live Activity / Dynamic Island** while one runs ("Claude
  Code · NotchApp · waiting"). Starting it while the app is closed needs push-to-start through
  APNs, which needs a server holding an APNs key. Without one: an ordinary notification via a
  `CKQuerySubscription` on `AgentSession` with generic text ("An agent on your Mac needs you"),
  since encrypted fields can't be shown in pushes. Whether a tiny relay is worth it is a decision
  for later.
- Never answer a permission prompt from the phone. Hooks stay observational, as in the notch.

### Phase 3: Shelf across devices (first version built 2026-12-02, through iCloud only)
Built: Send to iPhone in a Shelf file's menu; on the phone, the Clipboard tab's Shelf (files from
the Mac, Quick Look, share, remove) with Send to Mac (Photos, Files), and Send to Mac in the share
sheet (files wait in the App Group until the app next runs). A file goes as a `SyncDrop` and
`SyncDropPart`s of 560 KB in the encrypted payload: end-to-end encrypted, no CKAsset, no schema
change. Up to 40 MB. The receiver deletes the records; a send nobody took goes after a day (Mac).
Left: LocalSend for nearby and big files; an outgoing list that survives the Mac quitting.

Original plan:
- iPhone → Mac: share sheet "Send to Mac's Shelf". Mac → iPhone: "Send to iPhone" on a shelf item.
- Nearby: the Mac already speaks LocalSend (`LocalSendService`). The iPhone app speaks the same
  protocol, so nearby transfers are direct, fast and never touch iCloud.
- Away: a `CKAsset`. Assets aren't end-to-end encrypted without Advanced Data Protection, so the
  bytes are sealed first with a key kept in iCloud Keychain (`kSecAttrSynchronizable`), which both
  devices have. Expires like quick drops do.

### Phase 4: Your Mac at a glance (battery and playing done 2026-12-01)
Built: `SyncMac` with battery in 5% steps, charging, plugged in and what's playing, shown in NP's
Mac tab and the "Your Mac" widget; the control cards (Keep Awake, timer, dark mode…); a timer
running on the Mac as a Live Activity countdown (`TimerActivityAttributes`, from `controls.timerEnds`,
2026-12-02). Left: a Stop button on that Live Activity.

Original plan:
- Battery and charging, what's playing, timer; play/pause/skip from the phone.
- Live control needs a direct connection: Bonjour + Network.framework on the same network, paired
  once (a code shown in the notch, used as a TLS pre-shared key), so nothing else on the Wi-Fi can
  drive the Mac.
- Widgets show the last known state from CloudKit (written rarely: on charge thresholds, not
  every minute).
- Timer started on the Mac → Live Activity countdown on the phone (needs no updates once started).

### Phase 5: Reading what the Mac kept (built)
- Chats (Ask › Chats on your Mac) and the clipboard (its own tab), each with its switch on the Mac.
- Meeting notes (2026-12-02): `SyncMeeting` with the notes, action items, attendees and up to 150,000
  characters of transcript, the latest 20; Ask › Meetings on your Mac. Off until Meeting notes on
  iPhone is turned on.

## Decisions for you

1. Repo: keep it here (recommended) and accept that it's public, or a private repo.
2. App Store name: "NotchApp" may be taken, and an iPhone has no notch; the Dynamic Island is
   its counterpart. The display name is one line in `project.yml`.
3. Minimum iOS: 26 (set now). It gets Liquid Glass to match the Mac app and leaves out only the iPhone
   XS, XR and older. iOS 18 would widen reach and need fallbacks for the glass.
4. Phase 2: a small push relay for Live Activities while the app is closed, or notifications only.

## Risks

- **Bundle ID or container ID taken** (day one, step 2). Everything else is easy to move.
- **Team change breaks Mac updates** unless the `TRUSTED_TEAMS` bridge ships first (step 1).
- **Dev vs Production CloudKit:** a dev-signed Mac and a TestFlight phone don't see each other's
  data. Test in pairs: both Development, or both Production.
- **The Mac app is built outside Xcode.** `build.sh` embeds the profile and entitlements by hand.
  If macOS rejects the signature at launch (`taskgated`/AMFI in Console), the entitlements and the
  profile disagree: compare `codesign -d --entitlements - build/NotchApp.app` with
  `security cms -D -i <profile>`.

## Working on it

- `swift test --package-path Packages/NotchSync`: sync rules, no iCloud needed.
- `swift test`: the Mac app, including `TaskSyncTests`.
- `cd iOS && xcodegen && xcodebuild -scheme NotchApp -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build`.
- Simulator: run the **NotchApp Local** scheme. Sync is off there until the paid account; tasks,
  the note, widgets, the share sheet and Siri all work. (This Mac needed
  `sudo xcodebuild -runFirstLaunch` and `xcodebuild -downloadPlatform iOS` once.)
  With the team set up, the NotchApp scheme syncs in the simulator too if it's signed in to
  iCloud; push doesn't arrive there, so use pull to refresh.
- Sync testing uses your real tasks and note, in your own iCloud. Nothing else sees them.
