# Getting started

[Documentation](README.md)

## What you need

An Apple Silicon Mac (M1 or later) with macOS 14.4 (Sonoma) or later. It is one download for all of them; before macOS 26 the app looks plainer, without the glass.

## Install

Paste this line into Terminal; the same line updates Quorum later:

```bash
curl -fsSL https://quorum.agentbox.io.vn/install.sh | bash
```

[The script](https://quorum.agentbox.io.vn/install.sh) downloads the newest release, compares its checksum and puts the app into Applications (or `~/Applications` when you may not write to `/Applications`, or the app is already there). It asks for no password; an older Quorum goes to the Trash, and meetings and settings are not touched.

> [!NOTE]
> The app has no Apple Developer signature, so macOS blocks a copy that came through the browser. If you take [Quorum.dmg](https://github.com/zt-hky/quorum/releases/latest/download/Quorum.dmg) all the same, drag Quorum to Applications, try to open it once, then click **Open Anyway** in System Settings → Privacy & Security.

To build it from source, see [CONTRIBUTING](../CONTRIBUTING.md).

## Set-up: three steps

Each can be skipped, and Settings → General → "Set up again…" opens them again.

1. **Sound check.** A short recording of you and of a test sound. macOS asks for the microphone and the system audio now, not in your first meeting.
2. **Models.** One download for speech, speakers and the writer. It goes on after the window is closed. Or use an online AI with your own API key: Gemini, OpenAI, Claude, Groq, OpenRouter, DeepSeek or anything with an OpenAI or Anthropic compatible API, by its address.
3. **Calls.** The card, opening at login, names from web calls, the languages you speak.

## Permissions

| Permission | When | Why |
|---|---|---|
| Microphone | Sound check or first recording | Your side of the meeting |
| System audio recording | Sound check or first recording | The other people in an online meeting |
| Calendar (optional) | When you turn on "Take names from Calendar" | Names a recording after the event that is on |
| Automation of your browser or Notes (optional) | First use | Reads tab titles to name the meeting; saves minutes to Notes |
| Reminders (optional) | First send to Reminders | Adds the tasks of a meeting |

## Models and quality

"Quality" (Settings → Minutes) is the one choice most people make: **Automatic**, **Fast**, **Balanced** or **Best**. It picks the speech model and the writer by the memory of the Mac. "Best" shows only on a Mac where it brings a better model than "Balanced". Every model stands under Settings → Minutes → Advanced.

| Level | Speech model | Writer |
|---|---|---|
| Fast | Cohere Transcribe 2 Nano (0.5 GB) | `qwen3.5:4b` |
| Balanced | Cohere Transcribe 2 Compact (1.4 GB) | `qwen3.5:4b` below 16 GB, `qwen3.5:9b` from 16 GB |
| Automatic, Best | Compact below 24 GB, the full Cohere Transcribe 2 (2.4 GB) from 24 GB | `qwen3.5:4b` below 16 GB, `qwen3.5:9b` from 16 GB, `qwen3.5:27b` from 32 GB |

A full speech model you already have stays in use. The writer downloads are about 4.0 GB, 7.6 GB and 19.8 GB. A small model of 0.2 GB tells speakers apart, and the voiceprint model is inside the app. See [models and measurements](models.md).

The writer runs in [Ollama](https://ollama.com), which Quorum starts and stops itself; on a Mac without Ollama it downloads the engine along with the model.
