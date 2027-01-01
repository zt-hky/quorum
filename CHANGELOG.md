# Changelog

Newest first. Downloads are on the [releases page](https://github.com/zt-hky/quorum/releases).

## Next

**New**

- An iPhone app, still being tried out. It records the room with the microphone, writes down the words on the phone, and Apple Intelligence on the phone or an AI online of yours writes the minutes. Meetings, open tasks and search each have a tab, and an introduction shows the way at the first start. It looks and reads like the Mac app: open tasks, the sound coloured by speaker, and the light of an AI at work. A Live Activity shows the recording in the Dynamic Island and on the Lock Screen, with buttons to mark a moment and to stop, and a recording begins from Control Center, the Lock Screen, the Action button, a widget or Siri. It is built with Xcode; see [CONTRIBUTING](CONTRIBUTING.md).

- Sync between the Mac and the iPhone through a folder in iCloud Drive: Settings → Share → Sync. Meetings with their sound, transcripts, minutes, notes and deletions reach the other device, and edits made on both are merged. See [the iPhone page](docs/iphone.md).
- The iPhone sends minutes to Notion and Apple Reminders like the Mac, and to Apple Notes and other apps through the share sheet.
- Prompts for better minutes, on the Mac and the iPhone: save your own by name, start from ready-made ones (standard minutes, for management, technical, customer meeting), make one the default, and say what one particular meeting needs before writing its minutes again. Your prompt from earlier versions is the first in the list.
- The iPhone app has a new look: one bar with the same symbols and the record button on every page, hidden while a meeting is open, which gets smaller while the page is used and large again when tapped, a light in the colours of those who spoke on each meeting, and settings and places to send to as tiles.
- A stronger speech model for iPhones with 8 GB of memory or more: download Cohere Transcribe 2 Compact under Settings → Speech models. It writes after a recording while Quorum is in front.
- On the iPhone, minutes, words and notes of a meeting are a swipe apart. The player has play beside the time line, the speed, and a star and a note for the moment you hear.
- A new introduction on the iPhone: one drawing that follows the finger from page to page, from the sound around the table to the minutes, the player and the Mac. The steps of the set-up on the Mac pass over into each other too.
- Speech models are listed with their full names, sizes and how much each gets wrong, so they can be compared.

**Fixed**

- Quorum quit when an output was removed on the iPhone, when a notice was tapped, when headphones came or went at the moment the microphone opened, for a table row longer than a page in a PDF, for a note that begins with an impossible time, and for some answers of speech services of your own.
- A meeting without minutes opened on the iPhone with the sign of the transcript but the page of the minutes.
- A meeting deleted while it was being repaired after a crash came back.
- A long title in Vietnamese or Japanese could stop an export.

## 0.4.0 (2026-12-31)

**New**

- The transcript follows the sound like song lyrics. The sentence being said stands out and stays in view; click one to go there, double-click to correct it. The map at the right edge shows the whole meeting by speaker, and long meetings scroll smoothly.
- The minutes are a document to write in, as in Notion: headings, lists, tasks with owner and day, tables, quotes, text styles, code and links. A "/" menu, Markdown while typing, handles beside each line to add, move or turn it into something else, and a bar over selected words. All of it comes along in exports.
- Continue an old recording, add an audio file to it, or merge several into one.
- Keywords are also recognised by their sound, and Quorum learns how each one is misheard.
- Google Meet can be recorded by itself: Settings → General. Every other service has a rule of its own.
- Saved voices have a page in Settings: play, rename, merge, forget.
- A home page with the open tasks and the last meetings, shown when the app opens and no meeting is chosen.
- A new sign in the menu bar. Click it during a recording for the time, both sides, the live words and a note.
- While recording, the page stays at the newest words and lights the phrase said last.
- A new look: flat, smaller and lighter, with Liquid Glass on macOS 26 and later. Violet is you and what you choose, the others are amber, green, pink and blue, red is recording, and a moving light in several colours shows when an AI is at work.
- Minutes show a symbol for each section, times as pills, and the owner and the day of a task as tags under it. Each meeting in the list has its own sound as its face.
- Notion gets a page made for it: the summary set apart, tasks with real dates, and the whole transcript folded away at the end, a paragraph for each time somebody speaks.
- Every page works in a small window: the inspector opens from its button there, and versions are compared below their speaker.
- While recording, your notes have the page until somebody speaks. The time and the star of a note are tags; click one to hear that moment.
- Testing an AI asks one short question and is done in seconds. It can be cancelled.
- Settings and the first-run set-up say less and have one main button per step.
- Going between minutes, transcript and notes keeps each page where you left it, and nothing else in the window moves.

**Fixed**

- The app could quit when the inspector was opened in a narrow window.
- The app could quit during a long live transcript, after somebody spoke for long without a pause. Versions 0.3.1 and 0.3.2 have this fault.
- Minutes of a long meeting failed with error 524 when the AI online stood behind Cloudflare or another proxy. Answers now come in pieces, so the connection stays open while the AI writes.
- The transcript was drawn twice when the inspector opened or closed.
- Showing a running recording kept half a core busy: the sign in the menu bar was drawn several times a second. It is a red capsule with the time now.
- Titles of browser tabs were never read, and tabs of Safari not at all.

## 0.3.2 (2026-12-31)

- One app for macOS 14.4 (Sonoma) to 27, on Apple Silicon. Before macOS 26 it looks plainer, without the glass. ([#3](https://github.com/zt-hky/quorum/pull/3))
- Sharper pictures on Retina screens, and a real Vietnamese sample meeting. ([#2](https://github.com/zt-hky/quorum/pull/2))
- Sample meetings of a product kick-off and an app rollout. ([#1](https://github.com/zt-hky/quorum/pull/1))

## 0.3.1 (2026-12-31)

- The first release on GitHub.
