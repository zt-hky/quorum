# Troubleshooting

[Documentation](README.md)

## macOS says the app cannot be opened

The app has no Apple Developer signature, so macOS blocks a copy that came through the browser. Install with the [one line](getting-started.md#install), or try to open the app once, then click **Open Anyway** in System Settings → Privacy & Security.

## No sound from the other people

- Run the sound check again: Settings → General → "Set up again…".
- Allow system audio recording for Quorum in System Settings → Privacy & Security. The panel shows a warning and an "Allow" button when nothing is heard from the others.
- Make sure the call plays through this Mac, not a separate device such as a phone.

## Nothing from my microphone

Allow the microphone in System Settings → Privacy & Security, and check the input device in System Settings → Sound.

## The card does not appear

- "Show a card when I join a call" is on in Settings → General, and Quorum runs ("Open Quorum at login").
- You chose "Never ask" for that service.
- The app is not one Quorum knows as a call app; record from the menu bar or with ⌃⌥R.

## Speaker names do not show in web calls

Look at the line under the switch in Settings → General: it says what the extension sees. Keep the call's tab in sight or turn captions on, open the participants panel once, and use "Copy diagnosis" when you report a changed page.

## Minutes are not written

The line under the meeting's name says why, with the button that fixes it. Usual reasons: you are in another call, the models are still downloading, the Mac is waiting to be plugged in, or an online AI needs its key.

## Ollama

Quorum starts and stops [Ollama](https://ollama.com) itself; on a Mac without it, the engine is downloaded with the model. If you use a server of your own, check its address under Settings → Minutes and use "Test".

## The Mac gets slow or hot

Choose "Fast" under Quality, switch off the live transcript (it already pauses when the Mac is busy, hot or saving its battery), or set the minutes to start when the Mac is plugged in.

## A recording was cut off

After a crash the sound on disk is recovered; what is missing is noted in the meeting.

## Do the others know I record?

No. Tell them, and ask before you remember a voice.
