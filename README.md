<div align="center">

<img src="docs/images/icon.png" width="128" height="128" alt="Quorum icon">

# Quorum

**Records your meetings, transcribes them and writes the minutes, on the Mac itself.**<br>
No bot joins the call.

[![Latest release](https://img.shields.io/github/v/release/zt-hky/quorum?label=release&color=5b4fe0)](https://github.com/zt-hky/quorum/releases/latest)
![macOS 14.4 or later](https://img.shields.io/badge/macOS-14.4%2B-555)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-M1%20or%20later-555)
[![MIT license](https://img.shields.io/badge/license-MIT-555)](LICENSE)

[Website](https://quorum.agentbox.io.vn) · [Install](#install) · [Docs](docs/README.md) · [Tiếng Việt](README.vi.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/minutes-dark.png">
  <img src="docs/images/minutes.png" alt="The minutes of a meeting in Quorum: summary, decisions, tasks and open questions, each with its time" width="900">
</picture>

</div>

## Install

For an Apple Silicon Mac with macOS 14.4 (Sonoma) or later. Paste this line into Terminal; the same line updates Quorum later:

```bash
curl -fsSL https://quorum.agentbox.io.vn/install.sh | bash
```

[The script](https://quorum.agentbox.io.vn/install.sh) downloads the newest release, checks its checksum and puts the app into Applications. The app has no Apple Developer signature, so a [Quorum.dmg](https://github.com/zt-hky/quorum/releases/latest/download/Quorum.dmg) taken through the browser is blocked until you click **Open Anyway** in System Settings → Privacy & Security.

## What it does

### In the call

- **Notices calls.** A small card appears when an app or a browser tab starts one (Meet, Teams, Zoom, Slack, FaceTime, Zalo…). Click to record, or press ⌃⌥R anywhere. [Recording](docs/recording.md)
- **Stays out of the way.** A small pill shows the time and both sides. It stops by itself once the call is over and nobody speaks.
- **Live in the menu bar.** A click shows the time, both sides, the words being said and a place for a note.
- **Records two tracks.** Your microphone and everybody else, separately, so it always knows what you said.
- **Knows who is speaking** in Google Meet, Teams and Zoom on the web, with an optional browser extension.
- **Records by itself** the services you choose: one switch for Google Meet, a rule for each of the others.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/panel-dark.png">
  <img src="docs/images/panel.png" alt="The floating panel: live transcript, the card that offers to record, the pill and the question when the call ends" width="900">
</picture>

### The transcript

- **Follows the sound like song lyrics.** The sentence being said stands out and stays in view. Click one to go there, double-click to correct it; a map at the edge shows who speaks where. [Transcript](docs/transcript.md)
- **Vietnamese mixed with English.** Audio is cut at every pause, because the model writes one language per piece.
- **Knows your people.** Name a voice once; later meetings get the name by themselves, and Quorum asks when it is not sure. Settings → Voices lists them all.
- **Knows your words.** It collects names and jargon from your meetings, recognises them by their sound too, and learns how each one is misheard. [Keywords](docs/keywords.md)
- **Live transcript** while you record, if you want.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/transcript-dark.png">
  <img src="docs/images/transcript.png" alt="A transcript with every speaker named and a time on each turn" width="900">
</picture>

### The minutes

- **Written by themselves** after every meeting, on this Mac, and never while you are in another call. [Minutes](docs/minutes.md)
- **Shaped to the meeting.** 1:1, stand-up, interview, lecture or your own prompt.
- **Compared fairly.** Run several engines or writers, see only the differences, and pick before the names are shown.
- **A document to write in**, as in Apple Notes: headings, checklists, tables, a "/" menu and Markdown while typing, carried into every export.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/inspector-dark.png">
  <img src="docs/images/inspector.png" alt="The inspector: speakers and their share of the talking, keywords, versions and files" width="900">
</picture>

### Afterwards

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/home-dark.png">
  <img src="docs/images/home.png" alt="The home page: the tasks still open and the last meetings" width="900">
</picture>

- **Shows what is still open.** The home page lists the unfinished tasks of your last meetings, to tick off there.
- **Adds to a recording.** Continue an old one, add an audio file to it, or merge several into one. [Adding and merging](docs/recording.md#adding-and-merging)
- **Sends them on** to Notion, Apple Notes, Reminders, a Markdown folder (Obsidian), your own API request or a shell command; or as a formatted copy, a file or an email draft. [Sharing](docs/sharing.md)
- **Takes recordings too.** Import an audio or video file and it is treated like a meeting.
- **Answers your AI app.** A read-only [MCP server](docs/mcp.md) lets Claude and others search past meetings.
- **Speaks English and Vietnamese**, switched in the app at any time.

## Privacy

Everything runs on the Mac unless you choose otherwise. Audio or text leaves it only for the online AIs and destinations you turn on, with your own API key.

One switch, **Nothing leaves this Mac** (Settings → Share), refuses every request and hand-over that ends anywhere else; a ledger below it lists what left, never the content. [Privacy and data](docs/privacy.md)

## Quick start

1. Install and open Quorum. Run the sound check, download the models, or bring your own API key.
2. Join a call and click **Record** on the card, or press ⌃⌥R.
3. When the call ends, the minutes are written. Read them, correct them, send them.

More in [Getting started](docs/getting-started.md) and [Troubleshooting](docs/troubleshooting.md).

## Documentation

| Use | Under the hood |
|---|---|
| [Getting started](docs/getting-started.md) | [Privacy and data](docs/privacy.md) |
| [Recording and calls](docs/recording.md) | [Models and measurements](docs/models.md) |
| [Transcript and speakers](docs/transcript.md) | [AI apps (MCP)](docs/mcp.md) |
| [Keywords](docs/keywords.md) | [Architecture](docs/architecture.md) |
| [Minutes](docs/minutes.md) | [Contributing](CONTRIBUTING.md) |
| [Sharing and outputs](docs/sharing.md) | [Changelog](CHANGELOG.md) |

## Build it yourself

With the Command Line Tools or Xcode:

```bash
scripts/build-app.sh --install   # builds and copies Quorum.app to ~/Applications
scripts/package.sh               # builds dist/Quorum-<version>.dmg
scripts/test.sh
```

The [iPhone app](docs/iphone.md) is in the same folder and shares the code of the Mac app. It needs Xcode and is still being tried out: open `ios/Quorum.xcodeproj`, or run `scripts/ios.sh install <team>` with the iPhone connected.

Details in [Contributing](CONTRIBUTING.md).

## Credits and license

[MIT](LICENSE), except `Vendor/FluidAudio` (Apache 2.0) and the models and sound clip under `Resources` (CC BY 4.0), each with its own license file.

Built on [transcribe.cpp](https://github.com/handy-computer/transcribe.cpp), parts of [FluidAudio](https://github.com/FluidInference/FluidAudio), the WeSpeaker voiceprint model in its Core ML form by [FluidInference](https://huggingface.co/FluidInference/speaker-diarization-coreml) (CC BY 4.0), and [Ollama](https://ollama.com).

The English kick-off in `Tests/Demo` is taken from meeting ES2002a of the [AMI Meeting Corpus](https://groups.inf.ed.ac.uk/ami/corpus/) (CC BY 4.0), shortened and lightly trimmed. The Vietnamese one quotes [a planning call SkyNext put on YouTube](https://www.youtube.com/watch?v=vo6140uhZnU) (Creative Commons Attribution), with other names. The minutes of both were written for the pictures.
