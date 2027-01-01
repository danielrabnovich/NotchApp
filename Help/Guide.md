# NotchApp guide

This is what Search reads when someone asks about NotchApp itself ("what can you do", "how do I…",
"where's the setting for…"). Each `## Heading {pane}` is one topic; `{pane}` links it to that page of
Settings (the SettingsPane case name). Settings pages and the changelog are added automatically at
build time, so this file only needs what they can't say: how things fit together and how to use them.

## What NotchApp is
NotchApp turns the MacBook notch into a small control centre. Hover over the notch (or click it, or press the open shortcut) and it opens into a panel with tabs. Out of the box there are three: Search, Shelf and Tasks. Everything else (Home with music and calendar, Timer, Mixer, Controls, Stats, Tools, Agents) is an add-on you switch on in Settings → Add-ons. On displays without a notch, NotchApp draws one.

## What it can do (overview)
- Search: one bar that finds files on your Mac (by name, by what's in them, even by what a picture shows), answers questions from the web, gives the weather, reads your calendar, notes and tasks, carries out actions ("timer 10m", "add lunch with Sam friday 1pm", "dark mode on"), answers questions about what's on your screen, and does things in the app in front of you.
- Shelf: drag files onto the notch to park them, then drag them out into any app. Screenshots and downloads land there too; AirDrop and Taildrop zones send files on.
- Tasks & Notes: a to-do list with reminders and a scratchpad. Drop text, links or emails on the notch to make tasks.
- Glances: small live readouts beside the closed notch (music, timer, battery, clocks, stats…).
- Volume, brightness and charging shown in the notch instead of macOS's overlays.
- Add-ons: music player with visualizer, calendar with meeting alerts, timer and Pomodoro, per-app volume mixer, quick controls and camera mirror, system stats, network tools and a cleaner, coding-agent monitor.
- Clipboard history, live captions, Ramble (talk it out, get tasks back), meeting mode, Shortcuts and Siri actions.

## Opening the notch {general}
Hover the pointer over the notch: it opens after a short delay (set the delay, or switch to opening on click, in Settings → General → Opening). The keyboard shortcut ⌃⌥Space opens or closes it from anywhere (change it in Settings → Keyboard Shortcuts). With "Ready to type when it opens" on, the cursor is already in the search bar, so you can hover and start typing. Move the pointer away, or press Esc, to close it.

## Switching tabs {addOns}
Click a tab icon along the top of the open notch, swipe left or right with two fingers on the trackpad, press the back or forward button on the side of your mouse with the pointer over the notch, turn a mouse's wheel over the tab icons, or use the tab's shortcut (⌃⌥ plus a letter: G Search, M Home, F Shelf, T Tasks, R Timer, V Mixer, C Controls, I Stats, O Tools, A Agents). Which tabs appear is set in Settings → Add-ons.

## Search basics {assistant}
Type in the search bar and press Return. Search works out what you mean and goes to the right place: your files, the web, the weather, your calendar, your notes and tasks, an action, or your screen. Results as you type show apps, files and quick answers (math, unit conversion, dates). Many questions show as a card while you type: how far apart two cities are ("how far is Tokyo from Paris"), the time somewhere ("what time is it in Tokyo") or across cities ("3pm in Tokyo and London"), a bill to share ("$184 dinner, 4 people, 20% tip"), when you're free ("am I free Friday"), "timer 10 min", "battery", "storage", "sunset", "moon", "weather in Lisbon", any sum ("22*30+15", "$45 x 3", "240 + 15%", "sqrt 144", "2x + 3 = 11"; start with = when it could be something else, like "=24/7"), "15% of 240", "5 miles in km", "5 ft 11 in in cm", "45 days from now", "days since March 3", "time difference Tokyo London", "$300k over 30 years at 6%", "plot x^2 - 4", "#ff6a3d", "days until Christmas", "wake up at 7" for bedtimes, "flip a coin", "roll 2 dice". Return copies the answer, starts the timer (its card stays and runs down, with Pause and Stop) or flips again. A timer that's going comes back with "timer". Use ↑↓ to move through results, Return to open, ⌘Y to preview a file. "Search the web instead" / "Search my files instead" under a result switches. The glow around the search bar can be Apple Intelligence's colours, a white shimmer along its edge, or nothing: Settings → Appearance → Search bar. Without an AI model, Search still finds files by name, shows web links and the weather; a model adds written answers, smarter file finding and actions.

## Actions on a result (⌘K) {assistant}
With an app or file highlighted in the results, ⌘K lists everything you can do with it, each with its shortcut: for an app, open it, show it in Finder, hide, quit, restart or force quit it while it's running, copy its path or bundle identifier, Get Info, show its package contents, or uninstall it; for a file, open it in its app or another one, show it in Finder, Quick Look, Get Info, copy its path or the file itself, add it to the Shelf, AirDrop it, or move it to the Trash. Type to filter the list, ↑↓ and Return to run one, esc or ⌘K to close it. The shortcuts also work without opening the list (⌘⇧C copies the path, ⌘Q quits the app), except Move to Trash and Uninstall, which only run from the list.

## Emoji and symbols {assistant}
Type ":" in the search bar, then a name or a word for it (":fire", ":thumbs up", ":tada", ":uk"), or just ":" to browse every group with the ones you use most first. "emoji" on its own works too, and so does the Emoji & symbols shortcut (⌃⌥E unless you change it in Settings → Keyboard Shortcuts). Arrow keys move through the grid and Return types the emoji into the app you were in, keeping your clipboard as it was; ⌘C copies it instead. Tab goes through the skin tones (or click one under the preview), and the one you choose is remembered. Typed faces work as well (":)", "<3"). The last group, Characters, has the symbols people look for that aren't emoji: ⌘ ⌥ ⇧ ↩, arrows, ✓, °, €, ™ and the like. Emoji newer than your version of macOS can draw aren't shown.

## Setting up AI (models) {models}
Settings → Models chooses the model every feature uses by default, and lets Search & Chat, Text, Guide or Recall use a different one (Recall only ever uses one on this Mac). "On this Mac" uses Ollama: install it (brew install ollama), and NotchApp can start it and download a model for you; everything stays on your Mac. You can instead add your own key for a cloud model (Anthropic, OpenAI-compatible, DeepSeek, Z.ai…), which is smarter but sends what you ask to that provider. If you already pay for Claude or ChatGPT, choose "Claude Code (your Claude plan)" or "Codex (your ChatGPT plan)": NotchApp runs the claude or codex command you have installed, signed in with your plan, so there is no key to add and answers count toward that plan's usage limits. Install the tool first (code.claude.com or developers.openai.com/codex), then press Sign in in Settings → Models, which opens Terminal on the tool's own login. NotchApp never sees your login. On macOS 26 with Apple Intelligence, Apple's on-device model needs no setup. If answers fail with "Couldn't reach Ollama", start it from Settings → Models, or run `ollama serve`.

## Finding files {assistant}
Describe the file the way you remember it: "my resume", "the marketing slides from last week", "the pdf Sarah sent", "screenshot of the receipt", "a photo of a dog on a beach". Search looks through your home folder, ranks what it finds and explains why. Long searches keep going in the background and tell you when they're done. For picture contents, turn on "Search inside pictures" and "Search the text in screenshots" in Settings → Search & Chat → Files & folders. If it can't see Desktop, Documents or Downloads, allow folder access there too.

## Web answers {assistant}
Ask a question ("who won the game last night", "best ramen near UNC", "how to undo a git commit"): Search looks it up, reads the top pages and writes a short answer with numbered sources. Click a source to open it, or save the answer or a link to the Shelf with the tray button.

## Actions from the search bar {assistant}
Type what you want done: "timer 10 minutes", "pomodoro", "remind me to call mom tomorrow at 5", "add lunch with Sam friday 1pm", "move my 3pm to 4", "cancel tomorrow's standup", "volume 40", "dark mode on", "lock screen", "open Spotify", "skip this song", "jot down the door code is 4471". One safe action just happens with Undo; several, or moving and deleting events, are shown for you to confirm first. Type "/" to see every command.

## Command bar {assistant}
The search bar doubles as a command bar: type a setting's name to flip it ("haptics", "shadow off") or open its page, "translate … to Spanish", "define serendipity", web shortcuts ("yt lofi", "gh notchapp"), power commands (sleep, restart, lock), and window layouts ("left half", "maximize"). Menu items of the app in front show up too.

## Calendar questions {home}
Ask "what's on today", "am I free friday at 3", "when is my dentist appointment" or "next meeting": answers come from your real calendars (iCloud, Google, Exchange and others added in System Settings → Internet Accounts). Adding, moving and cancelling events works from the search bar too. Pick which calendar new events go to in Settings → Home → Calendar & meetings.

## Questions about your screen {assistant}
Ask "what's the right answer to this question", "explain this error", "summarize this page" or "what am I looking at": NotchApp captures the screen behind the notch (in memory only, never saved), reads its text and answers, searching the web when it needs facts. Press ⌃⌥S ("Ask about this") to capture the window in front first and then ask about it. Needs Screen Recording permission (System Settings → Privacy & Security → Screen & System Audio Recording; it's a different list from Accessibility). Turn it off in Settings → Search & Chat → Your screen. Carried on as a chat, each follow-up looks at that app's window again, so you can move to the next page and keep asking; pictures you add are read first.

## Sums and numbers {assistant}
Type a sum in Search or in a chat and the answer shows as you type: 22*30+15, 240 + 15%, (4+5)^2, 17 mod 5. It knows sqrt, log (base 10), ln or "natural log of 10", "log base 2 of 8", 5! or "5 factorial", "5 choose 2" and "5 permute 2", sin, cos and tan (radians, or add "degrees"), gcd, lcm, abs, round, floor(3.7), ceil(3.2), max(3, 7) and min(3, 7). Start with = when it could be read as something else: =24/7. Other bases: "255 in binary", "0o755", "ff in octal", "1201 base 3 to hex", "0xff + 1 in binary", any base from 2 to 36, and "2026 in roman numerals". Each dot on the card is one, up to 1,500; for bigger numbers and fractions, big dots stand for the largest place and smaller ones for the next two, and the card says what they're worth. Return copies the answer in Search; in a chat it's sent, and the card is the reply (click it to copy).

## Cards for developers {assistant}
Type "dev tools" in Search for a list. They're worked out on this Mac as you type or paste; Return copies the answer, and the smaller values on a card copy with a click.
- Paste a JWT (or copy one and type "jwt"): what it says, and when it runs out. Its signature isn't checked.
- Paste JSON (or copy it and type "json"): laid out and coloured, or the line that's wrong. "diff" compares your last two copies, "word count" counts what's copied.
- "sha256 hello" (also md5, sha1, sha384, sha512; on its own, of what's copied), "base64 hello", "base64 decode aGVsbG8=", "url encode a b", "html escape <b>".
- "uuid", "uuid v7", "strong password", "password 24" (kept out of clipboard history and chats), "lorem 50 words", "qr https://example.com" (Return copies the picture).
- "regex \d+ in order 66" marks what it finds; "regex \d+" alone tries it on what's copied.
- "0 9 * * 1-5" says when it runs and when it's next; "cron every weekday at 9am" writes the line. "1767225600" or "timestamp" for Unix time.
- "chmod 755" or "rwxr-xr-x", "http 404", "10.0.0.0/22", "5 GB at 100 Mbps", "unicode é", "u+1f600".
- "#ff6a3d" with its tints and shades (click one to copy it), "#777 on white" for contrast, "#ff0080 to #7928ca" for a gradient's CSS, "cubic-bezier(.4, 0, .2, 1)", "1920x1080 aspect ratio", "16:9 at 1200", "user id in snake case".

## Words and months {assistant}
"define serendipity", "ephemeral meaning" or "what does ephemeral mean" shows the entry from your Mac's own dictionary; the row under it opens Dictionary. "this month", "march 2027" or "calendar june" shows that month.

## Search in a chat {assistant}
A chat does what Search does. As you type, cards, commands, apps, files and answers come up over the field; ↑ goes up into them, Return does the highlighted one, and with none highlighted it sends your message. Esc puts them away. Commands ("timer 10m", "volume 40") run and say so in the conversation, and a running timer counts down there with Pause and Stop. Type : and the start of a name for emoji. Once a conversation is under way, short replies such as "3 weeks ago" stay part of it.

## Pictures and files in chats {assistant}
Paste a screenshot in a chat with ⌘V, drop files on it, or use the paperclip: text, code, PDFs and pictures. They show in the field before you send, with an x to take one off, and you can send them with no words. Click a picture in the conversation to see it full size. ⌘V with a screenshot in Search starts a chat about it. Pictures stay with the chat, encrypted, until you delete it. Seeing pictures needs a model that can (Claude, Codex or a vision model); the chat says so before you send if the one picked can't. To change a question you already sent, point at it and click the pencil, or press ↑ in the empty field: sending replaces it and what came after. ⌘N starts a new chat.

## Guide: ask out loud, and it points {guide}
Hold ⌃⌥H and ask about what's on screen: "where do I change the resolution?", "what does this button do?", "how do I export this as a PDF?". Let go and Guide answers in this Mac's voice while a pointer flies out of the notch to the control it's talking about. Tap the key instead of holding it to talk hands-free; it stops listening when you pause. Press it while Guide is talking to cut in, and follow up within a few minutes ("ok, now what?"). For something that takes several steps, Guide gives one step at a time: do it, and Guide notices the click, key or scroll, looks again and gives the next, until it's done (turn off "One step at a time" in Settings → Guide for the whole answer at once). A control scrolled out of sight is scrolled into view before the pointer goes to it. Say "do it for me" and Guide shows what it would do and starts when you press Start (or say yes); then it presses the buttons itself, a step at a time. Anything that could send, delete, buy, install or change something for good, or that it can't tell is harmless, waits for your Yes, with what it would really do written under the question (turn off "Clicks for you" to stop it doing things). While Guide is in control, the edge of the screen glows: keep your hands off the mouse and keyboard until it fades (it fades whenever a step needs you), or press Esc to stop. Choose how that looks (Glow, Subtle or Shimmer) in Settings → Guide. Guide can also read more than fits on the screen: "summarize everything in the dev channel on Discord from December 14" has it open the channel, scroll through that day and open a write-up, with every message word for word under the summary. Ask for something that takes a while ("have an agent compare the cheapest flights to Lisbon", "research this company and write me a summary", "draft a reply to this email") and Guide offers to hand it to a background agent: press Start and it runs on Claude Code with your Claude plan while you carry on, shows its progress in the Agents tab, and drops a banner when it's done. Click the banner, or say "open what the agent made", to read its write-up in its own window, with the other files it made and every step it took; "what did the agent find?" has Guide read it out, and "stop the agent" stops it. An agent can search the web, read the folders you name (never keys, passwords or hidden settings), read your calendar, NotchApp tasks and notes (never change them; turn that off in Settings → Guide → Agents), and write only in its own folder; it can't run commands, click, send anything or change your files, and it never asks for permission. Turn agents off, or pick their model, in Settings → Guide → Agents. Can't talk out loud? Press ⌃⌥Y, or the keyboard button on Guide's strip, and type. ⌃⌥L dims the screen so you can drag a box over part of it (or click a window), and Guide looks only there. The pointer's colour, the voice and Guide's own model are in Settings → Guide. Guide sees the screen only when you ask, never saves it, and never sees NotchApp's own windows. It needs Microphone, Accessibility and Screen Recording.

## Recall: finding what you saw {recall}
Recall remembers what was on your screen so Search can find it later: "what was that error in Terminal yesterday", "the pricing page I looked at Tuesday", "yesterday in Slack…", or type "recall" and what you're after. It's off until you turn it on in Settings → Recall, where you also choose how long it keeps things (a day, a week or a month; it never uses more than about 2 GB). When you switch apps, a window's title changes, or every 30 seconds while you're using the Mac, the window in front is read into text on this Mac (its text through Accessibility, or read off the picture when the app shows none) with a small picture. Search reads only that text, so it works with local models. It never captures NotchApp, password managers, private or incognito browser windows, a locked or idle Mac, or a screen being shared through Screen Sharing, and it waits on low battery, in Low Power Mode and when the Mac is hot. Type "pause recall" to stop it for a while ("resume recall" starts it again), "forget the last hour" to delete the past hour, or "erase recall" to delete everything. To know which page a browser had open, Recall asks Safari, Chrome, Vivaldi, Arc, Brave or Edge for the front tab's address; macOS asks once per browser whether NotchApp may (System Settings → Privacy & Security → Automation changes it later). Results open the page or document again (or the app), and ⌘Y shows the moment's picture. A one-line answer is written only by a model on this Mac, never a cloud one.

## Doing things in the app in front {assistant}
Type an instruction for the app you're using ("export as pdf", "new private window", "zoom in", "bold"): NotchApp looks through that app's own menus and runs the best match, or shows a few to choose from. It needs Accessibility permission. If nothing in the app's menus matches, Search treats it as a normal search.

## AI Commands {text}
Saved prompts you run on selected or copied text ("Fix grammar", "Summarize", "Make it shorter"), from the search bar or their own shortcuts. Add and edit them in Settings → Text; right-click one, or ⌥-click it, to add instructions for that run.

## The bar over selected text {text}
Turn on the switch at the top of Settings → Text and a small bar appears above any text you select in any app (a drag, or a double or triple click): Ask about this, Copy, Search in the notch, Translate, Add as a task, and your AI Commands. Rest the pointer on a button to see its name. Choose the buttons in the same place: the bar is drawn there as it looks, so drag a button to move it, click it to take it off, and click one in the list below to add it (up to nine). Reset puts back the built-in four and your first four AI Commands. The bar never takes the app's focus, so a command that replaces text puts the result straight back, and it goes at the next click, key or scroll. If you've selected something else by the time it's ready, or the answer came back incomplete, nothing is replaced and the result waits in the notch to copy. A command replaces up to 12,000 characters at a time.

## The Shelf {shelf}
Drag any file onto the notch and drop it on Shelf to park it; drag it out again into any app (mail, chat, Finder). Files you drop wait in a stack under the closed notch so you can drag them straight on; pin a file (right-click it) to keep it on the Shelf. Whatever you add is also copied, so you can paste it right away ("Copy what you add"). Drop on AirDrop to send to a nearby device, or on Taildrop to send to your own devices over Tailscale. Unpinned files clear after an hour by default (Settings → Shelf → Quick drops); the file itself stays where it is, and a copy only the Shelf had (a photo dragged from Photos, a screenshot's thumbnail) goes to the Trash an hour after it leaves the Shelf. Dragging a file out copies it and leaves the original where it is; hold ⌘ while dragging to move the original instead (or set Settings → Shelf → Dragging files out to Like Finder: moves on the same disk, ⌥ copies). Hold ⌥ as you drop a quick drop to keep it on the Shelf. No need to carry a file all the way up to the notch: shake it from side to side as you drag it and a small Shelf tray appears at the pointer. Drop it there, gather more files from other places, then drag the whole pile out together; the tray goes once it's empty, and its close button (on hover) puts it away with the files left on the Shelf. Turn it off with "Shake to summon a tray while dragging" (Settings → Shelf → Quick drops).

## Screenshots {shelf}
New screenshots land on the Shelf and on the clipboard automatically, so you can take one and paste it straight away. Turn this off with "Catch new screenshots" in Settings → Shelf. "Throw screenshots away when done" moves them to the Trash 15 minutes after you take them or a minute after you paste them, unless pinned. Search can also find old screenshots by the text in them.

## Clipboard history {shelf}
Text, links, images and files you copy are kept next to the Shelf (Settings → Shelf → Clipboard). Click one to copy it again; copied colours show as swatches. Copies from password managers, or marked private, are never saved. "Clean copied links" strips tracking from links as you copy them.

## Tasks and notes {tasks}
The Tasks tab is a to-do list: add a task by typing, by dropping text, a link or an email on the notch, or from the search bar ("remind me to…"). Due dates in plain words work ("friday", "tomorrow 3pm"). Swipe or click to complete. A morning brief and due-soon nudges drop down from the notch when tasks are due (Settings → Tasks & Notes → Reminders). Notes is a scratchpad for quick text.

## Ramble {tasks}
Press ⌃⌥J and talk (or type) everything on your mind; Ramble turns it into tasks, calendar events and a note for you to review. Dictation runs on this Mac.

## Glances {live}
Glances are small live readouts beside the closed notch: now playing, a timer or countdown, battery, a world clock, weather, CPU and memory rings, Focus, downloads in progress, unread counts and more. Rest the pointer on one for details. Choose which ones show, and which pop up by themselves, in Settings → Glances.

## Music and sound {home}
With the Music add-on on, Home shows what's playing in Music, Spotify or a browser, with album art, controls, a scrubbable progress bar and a visualizer, and you can switch the audio output. The Mixer tab sets each app's volume separately. Settings → Home (music) and Settings → Volume & Brightness (the mixer).

## Volume, brightness and charging {hud}
Volume and brightness changes show in the notch instead of macOS's overlay (Settings → Volume & Brightness; needs Accessibility so the keys can be caught). Plugging in shows a charging animation (Settings → Battery).

## Timer and Pomodoro {timer}
The Timer tab has countdowns, Pomodoro and a stopwatch: drag or scroll the ruler, use ← → to set it and Space to start and pause, or type "timer 25m" in Search. A running timer shows beside the notch.

## Meetings {home}
A heads-up drops down before meetings, with a Join button for Zoom, Meet and Teams links. Meeting mode adds a call timer and mute button beside the notch during calls, and can record the call (it asks first) and transcribe it on this Mac for notes and action items afterwards, with the call to play back from any line. After the call it tells the other side's voices apart (a 21 MB model, downloaded once) and names them when the call makes it clear ("thanks, Priya", "this is Sam"); click a speaker's name in the transcript to rename them, and a voice you've named is recognised in later calls. Type “record meeting” to record one in the room. Settings → Home.

## Controls, Keep Awake and camera {controls}
The Controls tab holds the quick actions you pick: toggles (dark mode, Wi-Fi, mic, Night Shift), a port viewer, speed test, copy text from the screen, colour picker. Keep Awake stops the Mac sleeping, optionally with the display off or the lid closed. The camera mirror shows a preview of yourself before a call. Settings → Controls & Camera. Updates for your other apps are listed under the sliders if you picked App updates when setting NotchApp up, or turn it on in Settings → Updates: every six hours it asks Homebrew and the apps' own sites what's new.

## Stats, tools and agents {stats}
Stats shows CPU, GPU, memory, temperatures and where the power goes. Tools has network info and a speed test, a cleaner, an app uninstaller and Bluetooth device batteries (Settings → Tools). Agents follows Claude Code, Codex and other coding-agent sessions, tells you when one is waiting, and lets you reply from the notch (Settings → Agents); a question about permission is answered in the terminal. The cleaner moves what you pick to the Trash; with Trash ticked too, it empties what was already there first.

## Live agent activity (Claude Code hooks) {agents}
Turn on "Live activity from Claude Code" in Settings → Agents and NotchApp adds read-only hooks to ~/.claude/settings.json. A working session then shows what it's doing right now ("Editing Pager.swift", "Build the app") and how many subagents it has out, in the Agents tab, the Home card and the Agents Glance's peek. When a turn ends, a Banner says which files it edited and how long it took; click it to go to that session's pane. The hooks never answer anything for Claude Code (there is no permission hook), and turning the switch off takes them out again. The first change keeps a copy of the file as settings.json.notchapp-backup.

## The notch command and MCP {agents}
NotchApp ships a command, notch (Settings → Agents → Install puts it on your PATH). notch run <command> runs it with a ring beside the notch and a Banner when it ends, with the exit code and how long it took; click the Banner to go back to that terminal. notch banner "Title" "detail" shows a Banner, notch progress 0.4 "Uploading" shows a ring (notch progress --done takes it away), notch shelf <files> puts files on the Shelf, and notch ask "Question?" A B waits for your choice in the notch and prints it. For coding agents, notch mcp is an MCP server: agents can report progress, show a Banner, put files they made on the Shelf, and ask you a quick multiple-choice question. Questions that ask for permission are refused: permissions are answered in the terminal only. Settings → Agents → Copy Command copies the line that adds it to Claude Code.

## Tips and what's new {general}
Now and then, after you've done something the long way a few times, a Banner shows a shorter way (a tab's shortcut, holding a Glance, shaking a file mid-drag, the clipboard history). Each tip shows once, at most one a day, and never during a call. After NotchApp updates itself, a Prompt says what's new, with a button to the full notes.

## Keyboard shortcuts {shortcuts}
Every tab and many actions have a shortcut, by default ⌃⌥ (Control-Option) plus a key. Change the shared modifier keys, rebind any shortcut or turn one off in Settings → Keyboard Shortcuts. If a shortcut doesn't work, another app may already use it: Settings shows which ones couldn't be registered.

## Permissions {permissions}
Settings → Permissions lists what NotchApp can use and what each permission unlocks: Accessibility (media keys, menus, in-app actions), Screen Recording (questions about your screen), Calendars, Contacts (birthdays), Microphone (captions, Ramble), Location (when to leave), and Files & Folders. Each one is asked for the first time its feature needs it. Builds signed without a developer certificate are seen by macOS as a new app after every rebuild, so permissions may need switching on again; remove the old NotchApp entry with − and add the app again if a switch looks on but doesn't work.

## Shortcuts and Siri
NotchApp's actions are in the Shortcuts app and Siri: start timers, add tasks, put files on the Shelf, show banners, captions and Glances. Your own shortcuts can run from the search bar and as Glance tiles.

## Privacy {about}
Everything runs on your Mac unless you choose a cloud model. Web searches send only the search words. Screen questions capture the screen in memory and never save it (the question and answer are kept with your chats); with a local model the picture never leaves the Mac. Clipboard history, chats, call transcripts and Recall are kept on this Mac only, encrypted with a key in your login Keychain. NotchApp has no accounts and no analytics. Settings → About → Privacy opens the full policy: what's kept and every service NotchApp talks to.

## Updates, beta versions and reporting a problem {about}
NotchApp checks for a new version a minute after it starts and once a day, and offers it in the notch; Settings → About → Check for Updates looks now. Tick "Get beta updates" there to also get test versions of the next release. An update installs only when it's NotchApp, signed by its developer, notarized by Apple and made for your version of macOS. If NotchApp runs from your Downloads folder or a disk image, it offers to move itself to Applications first, since it can't update itself from there. Settings → About → Report a Problem opens a new GitHub issue filled in with your NotchApp and macOS versions and your Mac's model; after a crash, the Report button adds a short summary of it. You see everything before anything is sent.

## Uninstalling NotchApp {about}
Settings → About → Uninstall NotchApp puts back everything NotchApp changed on your Mac: the Claude Code hooks and MCP server, the notch command on your PATH, the Keep Awake lid rule (it asks for your password to remove it), Caps Lock if it was a Hyper key, and the login item. It then moves itself to the Trash and quits. Tick "Also erase my NotchApp data" to delete tasks, notes, clipboard history, chats, transcripts, Recall and the keys you saved as well.

## Troubleshooting
- "Couldn't reach Ollama": start Ollama from Settings → Models, or run `ollama serve`, and check a model is downloaded.
- "Claude Code isn't signed in" or "Codex isn't signed in": press Sign in in Settings → Models, or run `claude auth login` / `codex login` in Terminal. Settings updates by itself once you're signed in. If the tool isn't found, set its Location there (run `which claude` or `which codex` to see where it is).
- "Needs an update" next to Claude Code or Codex: that version is too old for NotchApp. Press Update in Settings → Models (Claude Code updates in Terminal; for Codex, update it the way you installed it).
- Claude Code through your company's Amazon Bedrock or Google Vertex account: NotchApp uses the settings your Terminal sets up (your shell profile), so if `claude` works in Terminal it works here. Changed your profile? Press Check again in Settings → Models.
- "Structured output is unavailable": that model can't use JSON mode; NotchApp now asks for JSON in the prompt instead, so it should work after an update.
- A permission is on but the feature says it isn't: macOS may be holding the switch for an older build. Remove NotchApp from that list in System Settings and add it again, then reopen NotchApp.
- Search can't see a folder: allow Desktop, Documents and Downloads in Settings → Search & Chat → Files & folders.
- The notch doesn't open on an external display: turn on the fake notch in Settings → General → Displays.
- Something crashed: Settings → About shows recent crash reports; Report opens a GitHub issue with a summary you can read before sending.
- Web answers say they couldn't reach a search engine: add a free Brave Search API key in Settings → Search & Chat → Web, so answers come from Brave's official API.
