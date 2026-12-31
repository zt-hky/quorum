# Transcript and speakers

[Documentation](README.md)

![The transcript of a meeting, with each speaker named](images/transcript.png)

## Engines and languages

By default speech is transcribed on this Mac by Cohere Transcribe 2 ([which one](getting-started.md#models-and-quality)). Settings → Minutes → Advanced also lists online speech services, which get the audio with your own API key: Gemini Transcribe, OpenAI gpt-transcribe, Groq Whisper large-v3, Cohere Transcribe 2 (API), or a compatible server of your own.

Tell Quorum which languages you speak (English, Vietnamese, French, German, Japanese, Chinese and more: the models write 14). Audio is cut at every pause before it is transcribed, because the model writes one language per piece and drops the other. So Vietnamese mixed with English comes out right.

The app itself is in **English and Vietnamese**, switched at any time.

## Reading along

The transcript follows the sound like song lyrics: the sentence being said stands out, the rest steps back, and the page keeps up, also while you drag the timeline. Click a sentence to go there. Scrolling by hand pauses following, and "Back to now" resumes it.

The map at the right edge is the scroll bar: the whole meeting in the colours of the speakers, your stars, and the part you see. Point at it for the time and the name, click or drag to go there.

- ⌘F finds as you type, also Vietnamese typed without tone marks; ⌘G and ⇧⌘G step through the matches.
- Space plays and pauses; ⌥⌘← and ⌥⌘→ jump 5 seconds.
- ⌘1, ⌘2 and ⌘3 switch between minutes, transcript and notes.
- In the notes, a click on the time of a line plays the recording from there. A star marks a moment you found important.

## Editing

Double-click a sentence to correct it. A turn's menu gives it to another speaker, joins it with the turn above or splits it at the cursor. Click a name to hear five seconds of that voice before naming it, with the names seen in the call as suggestions, or to say that two voices are the same person.

## Voices

Name a speaker once and keep "Remember this voice" on; other meetings get the name by themselves, and every meeting makes Quorum surer. When it is not sure, it asks "Is this Lan?" instead of guessing. Your own voice is learned from the microphone in calls, so that Quorum also finds you in a room with one microphone.

Settings → **Voices** lists everybody Quorum recognises, with the meetings they were in and how much of their voice it has: play it, rename it, merge two entries that are one person, or forget it. Open questions wait there as well.

A voice is kept as 256 numbers, in `people.json` on this Mac only. **Ask people before you remember their voice.** Forget your own in Settings → Voices and it stays forgotten.

> Measured on 90 Vietnamese speakers, 15 of them remembered and 25 strangers at a time: 20 seconds of a voice remembered from one meeting are named right 85 times in 100, from four meetings 97 times. A stranger is taken for somebody remembered about once in 100. A voice heard for the first time over another microphone is harder (59 in 100 at a far one), so Quorum learns by itself from every meeting it is sure of. When it is not sure it does not name anybody, but keeps the likely person as a question.

## Live transcript

Shows the words as they are said, if you want: a light model listens along on the Neural Engine while you record, and steps back when the Mac is busy, hot or saving its battery. It is off until you turn it on, in Settings → General or beside the words; switched off there, it is off for that recording only.

> Measured on a call of 11 minutes at real speed with loudspeakers on, Vietnamese mixed with English: the first words of a phrase appear after 1.3 seconds, a phrase is final 0.8 seconds after its end, 12 to 13 words in 100 are wrong (the transcript made afterwards does better), and the engine takes 2% of one core, part of the GPU and 220 MB beside the 0.5 GB model.
