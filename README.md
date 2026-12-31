# Quorum

A native macOS app that records meetings, transcribes them and writes the minutes, on the Mac itself. No bot joins the call.

[Website](https://quorum.agentbox.io.vn) | [Install](#install)

![The minutes of a meeting in Quorum: summary, decisions, tasks and open questions, each with its time](docs/minutes.png)

- **Notices calls.** A small glass card appears when an app or a browser tab starts a call (Meet, Teams, Zoom, Slack, FaceTime, Zalo…). Click to record, or press ⌃⌥R anywhere (the shortcut can be changed); while it records, press it twice to stop. Left alone, the card goes away and the menu bar keeps the offer.
- **Stays out of the way.** While recording, a small pill shows the time and both sides. Click it for notes and the live transcript, drag it anywhere, or tuck it into the edge of the screen; the menu bar always shows that a recording runs. After the call it stops by itself once nobody speaks.
- **Minutes by themselves.** They are written after every meeting, on this Mac, and never while you are in another call. The AI sees whether it was a 1:1, a stand-up, an interview or a lecture and writes accordingly; another kind, or your own prompt, is one click.
- **Two tracks.** Your microphone and everybody else (system audio) are recorded separately, so it always knows what you said.
- **Real names in web calls.** An optional browser extension tells the app who is speaking and when you join and leave, in Google Meet, Microsoft Teams and Zoom.
- **Vietnamese mixed with English.** Audio is cut at every pause before it is transcribed, because the model writes one language per piece and drops the other.
- **Several AIs, compared fairly.** Run more than one engine or writer on a meeting (inspector → Versions), see only the differences, listen to a word by clicking it, and pick the best before the names are shown.
- **Knows your words.** Quorum suggests keywords by itself: people in your calls, words you correct, names and jargon that come up in two meetings. Accept one and the AI listens for it from then on; one you dismiss never comes back. Keywords said in a meeting are listed in its inspector (⌥⌘I); click one to hear it.
- **Knows your people.** Name a speaker once and keep "Remember this voice" on; other meetings get the name by themselves, and every meeting makes Quorum surer. When it is not sure it asks "Is this Lan?" instead of guessing.
- **Shows the words as they are said**, if you want: a light model listens along on the Neural Engine while you record, and steps back when the Mac is busy, hot or saving its battery.
- **Keeps the recording.** Microphone and system audio are opened again after a change of headphones or a nap of the Mac, a crash or a full disk costs nothing that was recorded, and whatever is missing is noted in the meeting.
- **Sends the minutes on.** Notion, Apple Notes, Reminders, a Markdown folder (Obsidian), your own API request or a shell command; or a formatted copy, a file, an email draft.
- **Takes recordings too.** Import an audio or video file and it is treated like a meeting recorded in a room.
- **Answers your AI app.** A read-only MCP server lets Claude and others search past meetings.
- **English and Vietnamese**, switched in the app at any time.

Everything runs on the Mac unless you choose otherwise. Audio or text leaves it only for the online AIs and destinations you turn on, with your own API key.

**Nothing leaves this Mac** (Settings → Share) is one switch for all of it. While it is on, every request, sign-in, SSH tunnel and hand-over that ends anywhere else is refused at the moment it is made, also when a link or a retry began it; servers on this Mac (`localhost`) go on working. That includes hosted models behind a local Ollama, Apple Notes and Reminders (they sync with iCloud), shell commands, folders of a cloud drive, email drafts and AI apps over MCP. Downloading a speech model or an Ollama model still works: nothing of yours goes along. A server of your own on this Mac that passes text on is beyond what Quorum can see.

The ledger below the switch (`ledger.json`) lists the last 500 times something left: when, what kind, how much, where to and from which meeting, never the content. What AI apps read over MCP is not in it.

## Install

Needs an Apple Silicon Mac with macOS 14.4 (Sonoma) or later. It is one download for all of them; before macOS 26 the app looks plainer, without the glass.

Paste this line into Terminal; the same line updates Quorum later:

```bash
curl -fsSL https://quorum.agentbox.io.vn/install.sh | bash
```

[The script](https://quorum.agentbox.io.vn/install.sh) downloads the newest release, compares its checksum and puts the app into Applications. The app has no Apple Developer signature, so macOS blocks a copy that came through the browser. If you take [Quorum.dmg](https://github.com/zt-hky/quorum/releases/latest/download/Quorum.dmg) all the same, drag Quorum to Applications, try to open it once, then click **Open Anyway** in System Settings → Privacy & Security.

Three steps follow; each can be skipped, and Settings → General opens them again.

1. **Sound check.** A short recording of you and of a test sound. macOS asks for the microphone and the system audio now, not in your first meeting.
2. **Models.** One download for speech, speakers and the writer. It goes on after the window is closed. Or an online AI with your own API key: Gemini, OpenAI, Claude, Groq, OpenRouter, DeepSeek or anything with an OpenAI or Anthropic compatible API, by its address.
3. **Calls.** The card, opening at login, names from web calls, the languages you speak.

"Quality" (Automatic, Fast, Balanced, Best) picks the models by the memory of the Mac: `qwen3.5:4b` below 16 GB, `qwen3.5:9b` from 16 GB, `qwen3.5:27b` from 32 GB, each with the speech model that suits it (1.4 GB for most, with a small one of 0.2 GB that tells speakers apart). "Best" shows only on a Mac where it brings a better model than "Balanced". Every model stands under Settings → Minutes → Advanced. The writer runs in [Ollama](https://ollama.com), which Quorum starts and stops itself; on a Mac without Ollama it downloads the engine along with the model.

### Build it yourself

With the Command Line Tools or Xcode:

```bash
scripts/build-app.sh --install   # builds and copies Quorum.app to ~/Applications
scripts/package.sh               # builds dist/Quorum-<version>.dmg
scripts/test.sh
```

With Xcode's license accepted (`sudo xcodebuild -license accept`) the build uses the macOS 27 SDK, otherwise the newest 26 SDK: SwiftUI's compiler plugin for 27 comes only with Xcode. The app runs on macOS 14.4 and later whichever SDK built it: `platforms` in `Package.swift` and `LSMinimumSystemVersion` in `Resources/Info.plist` say so, and `Sources/Quorum/OlderMacs.swift` holds what stands in for the parts of SwiftUI an older macOS does not have.

### Names from web calls

Settings → General → "Speaker names in web calls", then add the folder it shows at `chrome://extensions` with developer mode on. It works in Google Meet, Microsoft Teams on the web (work and personal) and the Zoom web client, and passes names and who is speaking only to the app on the same Mac, through a socket no other program can read. Version 1.2 reloads itself after an update of Quorum; coming from 1.1, click its reload arrow once.

A name is sent only when the page says so: the sound meter or speaking mark of a tile, the participants panel, live captions when you turned them on, or, in Meet and Teams, the audio stream once it has been heard together with one person's tile. The last two keep working while the tab is hidden; without them a hidden tab shows little, so keep it in sight or turn captions on. Settings shows what the extension sees; "Copy diagnosis" gives numbers and versions, no names, for reporting a changed page.

### Voices

A voice is kept as 256 numbers, in `people.json` on this Mac only. Ask people before you remember their voice. Your own is learned from the microphone in calls, so that Quorum also finds you in a room with one microphone; forget it in Settings → People & keywords and it stays forgotten.

Measured on 90 Vietnamese speakers, 15 of them remembered and 25 strangers at a time: 20 seconds of a voice remembered from one meeting are named right 85 times in 100, from four meetings 97 times. A stranger is taken for somebody remembered about once in 100. A voice heard for the first time over another microphone is harder (59 in 100 at a far one), so Quorum learns by itself from every meeting it is sure of. When it is not sure it does not name anybody, but keeps the likely person as a question.

### Live transcript

Off until you turn it on, in Settings → General or beside the words; switched off there it is off for that recording only. Measured on a call of 11 minutes at real speed with loudspeakers on, Vietnamese mixed with English: the first words of a phrase appear after 1.3 seconds, a phrase is final 0.8 seconds after its end, 12 to 13 words in 100 are wrong (the transcript made afterwards does better), and the engine takes 2% of one core, part of the GPU and 220 MB beside the 0.5 GB model.

## A meeting's page

One line under the name says where the meeting stands: recorded, being transcribed and how long that will take, who wrote the minutes and whether that happened on this Mac, where they were sent, or what failed, with the one button that fixes it.

- **While recording**: the words as they are said beside your notes, and in words whether both sides are heard. ⌘↩ marks the moment with a star; the minutes give starred moments priority. "Copy a line asking for consent" puts a sentence for the chat of the call on the clipboard, in the language of the minutes.
- **Minutes**: click a line to change it; add, delete and reorder lines, turn a decision into a task, tick tasks, set their owner and day. Every line with a time plays that moment.
- **Transcript**: ⌘F finds as you type, also Vietnamese typed without tone marks. Click a turn to correct it; its menu gives it to another speaker, joins it with the turn above or splits it at the cursor. Click a name to hear five seconds of that voice before naming it, with the names seen in the call as suggestions, or to say that two voices are the same person.
- **Inspector** (⌥⌘I): people, the keywords that were said and the ones suggested, every version with "Run again…" and "Compare versions", and the files.
- Space plays and pauses; ⌘1, ⌘2 and ⌘3 switch between minutes, transcript and notes.

## Send to

Settings → Share lists the places the minutes go. Each one is sent from the meeting's Share menu, or by itself after processing. The line under the meeting's name says where it went and what failed, with a button to try again. Sending again updates what was made before. By itself each output gets a meeting once, and only when its minutes are there or none were asked for.

- **Notion.** "Sign in with Notion" (through Notion's MCP server, no token to create), then search for the page or database. A personal access token can be pasted instead.
- **Apple Notes** and **Apple Reminders**. A note you edited is left alone and a new one is made. Reminders gets one item per task, with its day when the minutes name one.
- **Markdown folder.** Optionally with front matter for Obsidian.
- **Custom API request** (a webhook or callback), with ready-made ones for Slack, Microsoft Teams (Workflows webhook), Telegram and Zalo Bot. Secrets are kept in the Keychain; `http://` is accepted only on your own network. Network errors, 408, 429 and 5xx are tried again after 5 s, 30 s and 2 min.
- **Shell command.** JSON on stdin, file paths in `QUORUM_JSON`, `QUORUM_MARKDOWN`, `QUORUM_AUDIO_MIC` and `QUORUM_AUDIO_SYSTEM`, the event in `QUORUM_EVENT` and the meeting's ID in `QUORUM_MEETING`.

A request and a command can be called at three steps, each once for a meeting:

| Event | When | What is there |
|---|---|---|
| `recording.finished` | a recording ends, a file is imported, a cut recording is recovered | title, time and notes; for a request optionally the recording |
| `transcript.ready` | the speech is transcribed, before the minutes are written | the transcript |
| `minutes.ready` | the minutes are written | everything chosen under "What to send" |

With "Send the recording along" the request is a `multipart/form-data` form: `payload` has the body, `file` an M4A of both sides (about 14 MB for an hour). A command, and a request to this Mac, get the paths of the two tracks on disk in `audio`.

The body of a custom request is everything as JSON (`schema_version`, `event`, `meeting`, `minutes`, `transcript`, `markdown`, `audio`; `meeting` has `id`, `title`, `startedAt`, `duration`, `app`, `speakerNames` and `notes`), or your own JSON or text with placeholders: `{{event}}`, `{{id}}`, `{{title}}`, `{{summary}}`, `{{actions}}`, `{{minutes.markdown}}`, `{{transcript.text}}`, `{{secret.name}}`, `{{config.name}}`, with the filters `|truncate:200`, `|json` and `|slack`. Between quotes a value is escaped as text; on its own, `{{actions}}` inserts JSON. Signing follows [Standard Webhooks](https://www.standardwebhooks.com). For tasks in other apps (Jira, Todoist, Linear…), point a webhook at n8n, Zapier or your own script.

## Getting minutes out

The Share menu of a meeting copies the minutes or the transcript with their formatting (for Google Docs, Word, Slack, Zalo, Mail…), copies Markdown, exports PDF, Word (DOCX), Markdown, plain text or SRT subtitles, and opens an email draft with the PDF attached. Nothing is sent until you send it.

## Importing a recording

File → Import audio or video (⌘O), or drop files on the window: m4a, mp3, wav, mp4, mov and whatever else macOS plays. The file name becomes the title, the file's date the date of the meeting. It then goes through the same steps as your own recordings.

## AI apps (MCP)

`Quorum.app/Contents/MacOS/quorum-mcp` is a local [MCP](https://modelcontextprotocol.io) server over stdio with five read-only tools: `list_meetings`, `search_transcripts` (Vietnamese may be typed without tone marks), `get_minutes`, `get_transcript` and `list_action_items`. It works while Quorum is closed, never gives out audio or voiceprints and writes nothing. Settings → Share → "Let an AI app read my meetings" copies the setup for Claude Desktop, Claude Code and other clients. What the AI reads is sent to its service, so it leaves your Mac.

## Which model

"Quality" picks one by the memory of the Mac. All of them write 14 languages.

| | Model | Vietnamese | Mixed | English terms right | Size | Times real time |
|---|---|---|---|---|---|---|
| **Best**, and Automatic from 24 GB | Cohere Transcribe 2, Q8 | 3.8% | 13.6% | 45% | 2.4 GB | 26 |
| **Balanced**, and all but Fast below 24 GB | Cohere Transcribe 2, Q4 | 3.8% | 13.7% | 44% | 1.4 GB | 26 |
| **Fast**; the live transcript uses the same model on the Neural Engine | Cohere Transcribe 2 Nano, Q8 | 6.3% | 15.5% | 38% | 0.5 GB | 65 |

Word error rate on a MacBook with M4 and 16 GB: 240 FLEURS clips (Vietnamese) and 240 ViMedCSS clips (Vietnamese speech with English medical terms), punctuation and case ignored, Vietnamese given as the language. Clip by clip, best and balanced differ by no more than chance.

The live transcript and telling speakers apart run on the Neural Engine, which leaves the graphics chip to the writer and to other apps. Some chips have given nonsense for models that are right on others, so after the download each of the two hears a short clip with two voices once. If the answer is wrong, Quorum fetches the same model for the graphics chip instead and says so under Advanced. macOS translates a model for the chip at its first load, which took 6 to 17 seconds here; that happens after the download, not in a meeting.

Tried on 60 other clips of each set, and not offered: TinyASR (6.9% and 16.9%), Qwen3-ASR 1.7B (7.8% and 18.2%), Whisper large-v3-turbo (10.8% and 24.0%). TinyASR has a Vietnamese pack but none for Vietnamese and English together; its packs with English are for Spanish, Italian and Portuguese, Persian, Khmer, and Russian and Ukrainian.

Writers for 16 GB, on five made-up Vietnamese and English meetings of nine to ten minutes (`Tests/Writers`). What counts as kept is a search for spellings, so a fact left out on purpose counts as lost.

| | `qwen3.5:9b` (default) | `gemma4:12b` |
|---|---|---|
| Valid JSON, right kind of meeting | 5 of 5, 5 of 5 | 5 of 5, 5 of 5 |
| Numbers and dates kept | 26 of 39 | 25 of 39 |
| Technical terms kept | 31 of 32 | 27 of 32 |
| Tasks with the right owner | 12 of 13 | 10 of 13 |
| Memory while writing | 8.7 GB | 9.7 GB |

## Automation

`quorum://record`, `quorum://stop`, `quorum://open?id=last`, `quorum://process?id=last&engines=cohere-2&writers=ollama`. Any app or web page can open such a link, so `record` and `stop` ask in the panel first, and `process` runs only what works on this Mac or is switched on for automatic use; for another online AI Quorum asks.

Meetings are plain files in `~/Library/Application Support/Quorum/meetings/<id>/`: `mic.wav`, `system.wav`, `meeting.json`, `transcripts/`, `minutes/`, `voiceprints.json`. When an AI runs again, a result you edited stays beside the new one as `<AI>@1.json` and can be chosen again. `gaps` in `meeting.json` lists what a recording misses.

## Code

Without a Mac at hand, push a branch and open a pull request: CI builds and tests the app on macOS, starts the same build on macOS 15, and attaches pictures of its screens from both, drawn from the sample meetings in `Tests/Demo`.

To add a language, copy `Resources/Localization/vi.lproj` and translate the right-hand side. A test checks that no text of the app is missing.

`Sources/QuorumCore` is the logic without UI and has the tests. `Sources/Quorum` is the app. `extension` is the browser extension; `bun test ./Tests/Extension` runs it in a real Chromium against copies of the pages. `Vendor/TranscribeCpp` is the Swift binding of [transcribe.cpp](https://github.com/handy-computer/transcribe.cpp) 0.6.0, unchanged. `Vendor/FluidAudio` holds the few parts of [FluidAudio](https://github.com/FluidInference/FluidAudio) 0.18.8 (Apache 2.0) that run two models on the Neural Engine, rewritten to be small; see its `NOTICE`. The voiceprint model is WeSpeaker ResNet34 in the Core ML form of [FluidInference](https://huggingface.co/FluidInference/speaker-diarization-coreml) (CC BY 4.0).

## License

[MIT](LICENSE), except `Vendor/FluidAudio` (Apache 2.0) and the models and sound clip under `Resources` (CC BY 4.0), each with its own license file. The English kick-off in `Tests/Demo` is taken from meeting ES2002a of the [AMI Meeting Corpus](https://groups.inf.ed.ac.uk/ami/corpus/) (CC BY 4.0), shortened and lightly trimmed. The Vietnamese one quotes [a planning call SkyNext put on YouTube](https://www.youtube.com/watch?v=vo6140uhZnU) (Creative Commons Attribution), with other names. The minutes of both were written for the pictures.
