#!/bin/bash
# Generates training questions per route with Claude Code (one call each), into gen/<name>.txt.
cd "$(dirname "$0")"
desc() { case "$1" in
 web_known) echo 'general-knowledge questions a well-read assistant can answer from memory with no internet: definitions, unit and science facts, history, geography, grammar, translations of given words, how-to for stable software (git, Excel, Python), cooking basics, explanations of concepts, trivia. Nothing time-sensitive.';;
 web_fresh) echo 'questions that need a live internet search because the answer changes or is recent: news, scores and results, prices and stock or crypto quotes, current/latest versions or releases, store hours and holiday openings, local places near me, flights and travel availability, product recommendations for this year, recent events, who currently holds a role, upcoming release dates.';;
 weather) echo 'weather questions: forecasts, temperature, rain, snow, wind, umbrella or jacket needed, for today, tomorrow, the weekend, or a named city.';;
 files) echo 'requests to find a document, photo, screenshot, recording or folder saved on the person'"'"'s own Mac, often without saying "file": "my resume", "the invoice from acme", "slides from the kickoff", "photo of the dog at the beach", "the spreadsheet with q3 numbers", "the pdf mark sent". Short, search-bar style.';;
 actions) echo 'commands for a Mac assistant app to DO something: add reminders or to-dos, plan a project into tasks, jot a note, start timers, add/move/cancel calendar events ("lunch with sam friday 1pm"), play/pause/skip music, volume, brightness, dark mode, Wi-Fi, mute mic, lock screen, take a screenshot, open or quit an app.';;
 calendar) echo 'questions about the person'"'"'s own schedule, agenda, meetings, free time and tasks due: "what'"'"'s on today", "am I free thursday at 2", "when is my next meeting", "what do I have to do this week".';;
 notes) echo 'questions about what the person wrote down in their notes app or to-do list inside this assistant: saved codes, things they noted, their tasks about a topic, lists they made. Not documents on disk.';;
 screen) echo 'questions about something currently on the person'"'"'s screen, pointing at it with "this" or "here": explain this error, summarize this article, answer this quiz question, is this code right, translate this, reply to this email, what does this chart show; and rewriting text given after a colon: "make this friendlier: ...".';;
 help) echo 'questions about this assistant app itself (a Mac notch app called NotchApp, addressed as "you"): what it can do, how to use its features (clipboard history, screenshots, shelf, music, timers, Recall, Guide), where settings are, shortcuts, what is new in the app, why a feature of the app is not working.';;
 esac; }
for r in web_known web_fresh weather files actions calendar notes screen help; do
  ( claude -p --model sonnet --tools "" --strict-mcp-config --setting-sources "" --no-session-persistence \
    --system-prompt "You write realistic test data. Output only the requested lines, nothing else." \
    "Write 220 different things a person might type into their Mac's search bar, one per line, no numbering, no quotes. Category: $(desc $r) Vary length (1 to 18 words), wording, casing, typos now and then, and topics widely. Mix questions and terse keyword queries. Do not repeat a template." > gen/$r.txt ) &
done
wait
wc -l gen/*.txt
