# Privacy and data

[Documentation](README.md)

Everything runs on the Mac unless you choose otherwise. Audio or text leaves it only for the online AIs and destinations you turn on, with your own API key.

## Nothing leaves this Mac

Settings → Share → "Nothing leaves this Mac" is one switch for all of it. While it is on, every request, sign-in, SSH tunnel and hand-over that ends anywhere else is refused at the moment it is made, also when a link or a retry began it; servers on this Mac (`localhost`) go on working. That includes hosted models behind a local Ollama, Apple Notes and Reminders (they sync with iCloud), shell commands, folders of a cloud drive, email drafts and AI apps over MCP.

Downloading a speech model or an Ollama model still works: nothing of yours goes along. A server of your own on this Mac that passes text on is beyond what Quorum can see.

## Sync

With [sync](iphone.md#sync-with-the-mac) on, meetings and their sound lie in the folder you chose, for example in iCloud Drive. Quorum does not encrypt them there; who can open the folder can read them. API keys, voiceprints, saved voices and settings are never put in it. "Nothing leaves this Mac" stops it.

## The ledger

Below the switch, "What left this Mac" (`ledger.json`) lists the last 500 times something left: when, what kind, how much, where to and from which meeting, never the content. What AI apps read over MCP is not in it.

## Keys and voices

API keys are kept in the Keychain, and each goes only to the host it was saved for. Voiceprints stay on this Mac ([voices](transcript.md#voices)).

## Where your data is

Everything is plain files in `~/Library/Application Support/Quorum`:

```text
meetings/<id>/
  meeting.json        title, time, speakers, notes, what was sent; gaps lists what a recording misses
  mic.wav             your microphone
  system.wav          everybody else
  *.peaks             the waveform
  transcripts/*.json  one per speech engine
  minutes/*.json      one per writer; an edited result stays beside a new one as <AI>@1.json
  voices.json
  voiceprints.json
models/               downloaded models
people.json           saved voices
words.json            suggested keywords
ledger.json           what left this Mac
deliveries.json       what was sent to which output
outbox/               documents waiting for a private hub
```

Settings are kept in the macOS preferences (`vn.io.kyng.quorum`). Deleting a meeting moves its folder to the Trash.
