# iPhone

[Documentation](README.md)

The iPhone app is still being tried out. It needs iOS 26.1 and is installed from Xcode ([how](../CONTRIBUTING.md)). With a free Apple Account it opens for seven days; installing it again gives seven more and keeps the meetings.

It records what its microphone hears in the room. iOS lets no app hear the calls of other apps, so calls are for the Mac.

## Hearing a meeting again

Minutes, words and notes of a meeting lie side by side: swipe, or tap their symbols. The player below them has the play button beside the time line, the speed from 0.75× to 2×, and steps of 10 seconds. Its star marks the moment you hear and its pencil takes a note for it, as during the recording; both go into the notes at their place in time and show on the time line.

## Who writes the minutes

The words are written down on the phone. Cohere Transcribe 2 Nano on the Neural Engine writes them during the recording and also works while the phone is locked. An iPhone with 8 GB of memory or more can have a stronger model too, Cohere Transcribe 2 Compact: fetch it under Settings → Speech models, 1.4 GB. That page has every model the phone can use with its full name, its size and how much it gets wrong, so they can be compared; the one with the tick writes down your recordings. After a recording it writes the words while Quorum is in front. It runs on the graphics chip, which iOS refuses to apps in the background, so when you leave the app or lock the phone, Nano goes on with the work and the stronger model takes over again when you return. The transcript names the model, or both. After the download the stronger model hears a short clip once; if it gets that wrong or does not load, the page says so and Nano does all the work.

For the minutes there are two ways, under Settings → AI:

| | Apple Intelligence | An AI online |
|---|---|---|
| Needs | iPhone 15 Pro or later | An API key, or a server of your own |
| Costs | Nothing | What the service asks |
| The words | Stay on the iPhone | Go to the service |
| Minutes | Shorter, and they miss more | Better |

The iPhone uses the model that comes with iOS: on an iPhone 17 Pro, Air or later the one with 20 billion parameters, on others the one with 3 billion. It reads little at once, so a meeting is written in parts of about five minutes and put together. On an iPhone 17 Pro Max the five made-up meetings in `Tests/Writers`, 9 to 10 minutes each, took 41 to 70 seconds apiece. It found 12 of the 13 tasks looked for with the right owner, but 25 of 39 facts such as prices and dates, so read its minutes beside the transcript. A deadline is kept only when its words were said.

## Sync with the Mac

1. On the Mac, open Settings → Share → Sync and choose iCloud Drive.
2. On the iPhone, open Settings → Sync and choose iCloud Drive, the same place.

Quorum makes a folder `Quorum` there. Meetings with their sound, transcripts, minutes, notes, names of speakers and ticked tasks go both ways; settings, API keys and saved voices stay where they are. Sound takes about 14 MB an hour. The iPhone syncs when the app opens, after each change and when the list is pulled down.

- A meeting edited on both sides is merged. Where both changed the same minutes, the other text stays as a version.
- Deleting a meeting deletes it on the other device too, unless that one has an edit the first never saw.
- Stopping the sync deletes nothing.
- The files are not encrypted by Quorum. Check your company's rules first.

Any folder both devices can open works, not only one in iCloud Drive.

## Sending minutes

Notion and Apple Reminders work as [on the Mac](sharing.md). iOS lets no app write into Apple Notes, so there the share sheet opens; with sync on, the Mac can make the note by itself and iCloud brings it to the iPhone. PDF, Word and Markdown files go through the share sheet too.
