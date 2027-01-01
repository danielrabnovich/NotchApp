# NotchApp Privacy Policy

_Last updated: December 31, 2026_

NotchApp is a Mac app that runs on your computer. It has no accounts, no analytics, no tracking and no
servers of its own. Nothing about you or how you use NotchApp is collected by its developer.

This page lists everything NotchApp keeps on your Mac and every service it talks to, and when.

## What stays on your Mac

The optional snippet expansion shortcut uses Accessibility to read and replace the selection in the focused field when invoked.
It does not monitor typing or use the clipboard. Automated workflow triggers use macOS app launch and wake notifications.
Scratchpad changes from workflows and the floating editor follow your existing iPhone Link settings.

| What | Where | Protection |
|---|---|---|
| Themes, workflows and layouts | NotchApp’s local preferences | Unencrypted. Includes workflow text, selected app identifiers and window IDs, positions and sizes. Layouts store no window titles or screenshots. |
| Snippets and quicklinks | NotchApp’s local preferences | Unencrypted. Copying a snippet puts it on the system clipboard. Opening a quicklink sends the URL and substituted search terms to your browser and the chosen site. |
| Clipboard history (off until you turn it on) | `~/Library/Application Support/NotchApp/Clipboard` | Encrypted (AES-GCM) with a key in your login Keychain |
| Chats, and questions answered in Search | `~/Library/Application Support/NotchApp/Chats.json` | Encrypted |
| Pictures you add to a chat (a smaller copy, removed when you delete the chat) | `~/Library/Application Support/NotchApp/ChatPictures` | Encrypted |
| Call recordings and transcripts (only when you ask NotchApp to record) | `~/Library/Application Support/NotchApp/Meetings` | Encrypted once the call has been transcribed |
| Recall: what was on screen (off until you turn it on) | `~/Library/Application Support/NotchApp/Recall` | Pictures and text encrypted; a search index of words stays on disk so Recall can search them |
| Tasks, notes, the scratchpad, the Shelf, settings | `~/Library/Application Support/NotchApp`, NotchApp's preferences | Readable only by your macOS account |
| The picture index (labels and text found in your images) | `~/Library/Application Support/NotchApp` | Readable only by your macOS account |
| API keys and tokens you paste (AI providers, GitHub, Vercel, Linear, Sentry, Brave Search) | Your login Keychain | Keychain |

Recall never captures password managers, private browser windows or a screen you're sharing, and you
can pause it or erase it at any time. Screen questions ("what's this error") capture the screen in
memory and never save it; the question and its answer are kept with your chats. Clipboard history skips anything a password manager marks as private.

Settings › About › **Uninstall NotchApp** removes everything above (when you tick "Also erase my
NotchApp data") and undoes every change NotchApp made to your Mac.

## When NotchApp goes online

NotchApp only contacts a service when you use the feature that needs it.

| Feature | Service | What's sent |
|---|---|---|
| Web answers in Search | Brave Search (its API if you added a key), DuckDuckGo, Bing, then the top result pages | Your search words; ordinary page requests |
| Written answers with a cloud model (only if you chose one) | The provider you picked: Anthropic, OpenAI, OpenRouter, Google Gemini, Groq, DeepSeek, Z.ai or your own server | Your question and the context it needs (search results, the text of a screen you asked about) |
| Claude Code / Codex as the model | Runs the `claude` or `codex` command already on your Mac, under your own sign-in | As above, through that tool |
| Weather | Open-Meteo (api.open-meteo.com) | The place's coordinates, or the city name you typed. Typing a whole city after "weather in" in Search asks for it before you press Return, and sends only that city's coordinates |
| Synced lyrics | LRCLIB (lrclib.net) | The song's title, artist, album and length |
| Where your traffic exits (VPN, Network) | ipinfo.io, Cloudflare (1.1.1.1) | An ordinary request, which shows them your IP address |
| Speed test | Apple's servers, through macOS's `networkQuality` | Test traffic |
| Site icons in answers | The site itself (`/favicon.ico`) | An ordinary request |
| Picture search by description (optional download) | Hugging Face and GitHub (Apple's MobileCLIP model), once | Nothing about you; a download |
| Telling voices apart in calls (optional download) | Hugging Face (FluidInference's models), once | Nothing about you; a download |
| Developer add-ons (only those you turn on) | GitHub, Vercel, Linear, Sentry | Requests with your own token, to read your own data |
| LocalSend and Taildrop | Devices on your own network or tailnet | The files you send |
| Updates for your other apps (off until you pick it when setting up; on if you had NotchApp before that was asked) | Homebrew (through your own `brew`), and the update address of each app that has one | Ordinary requests, every six hours, which show them your IP address |
| Updates | GitHub (api.github.com, raw.githubusercontent.com) | A request naming NotchApp's version |

Updates and the list of features switched off remotely (used only if a macOS update breaks a feature
badly) are read once a day from NotchApp's public GitHub repository. GitHub sees your IP address, as
with any web request; no identifier is sent.

## Permissions

macOS asks before NotchApp can use Accessibility, Screen Recording, the microphone, the camera, your
calendars, contacts or location, and each is asked for the first time a feature needs it.
Settings › Permissions lists them all.

## Crash reports

When NotchApp crashes, macOS writes a report on your Mac. NotchApp tells you and offers to open a
GitHub issue filled in with a short summary, which you read and decide whether to send. Nothing is
sent by itself.

## Children

NotchApp isn't directed at children and collects nothing from anyone.

## Changes and contact

Changes to this policy are listed in this file's history on GitHub. Questions:
[open an issue](https://github.com/danielrabnovich/NotchApp/issues).
