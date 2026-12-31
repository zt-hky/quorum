# Recording and calls

[Documentation](README.md)

## Starting and stopping

| How | What happens |
|---|---|
| The glass card | Appears when an app or a browser tab starts a call (Meet, Teams, Zoom, Slack, FaceTime, Zalo…). Click **Record**. Left alone, the card goes away and the menu bar keeps the offer. |
| ⌃⌥R, from any app | Starts a recording; while it records, press it twice to stop. The keys can be changed in Settings → General. |
| Menu bar | Click the sign for "Record meeting", or "Record this call" when one is on, and for your last meetings. |
| Home page | The **Record** button. |
| The pill | Stop button, with a second click to confirm. |
| Links | `quorum://record` and `quorum://stop` ask first ([sharing](sharing.md#links)). |

Quorum notices a call by the apps that use the microphone; it hears nothing until you record. The card can be switched off ("Show a card when I join a call").

## While it records

A small pill shows the time and both sides. Click it for notes and the live transcript, drag it anywhere, or tuck it into the edge of the screen.

The menu bar always shows that a recording runs: its sign becomes a capsule with the time and the moving sound. Click it for the sound of both sides (you above the line, the others below), the words as they are said, a quick note and the stop button.

 The floating panel asks macOS to stay out of shared screens, although since macOS 15 ScreenCaptureKit ignores that.

The meeting's window shows the words as they are said (when the live transcript is on) beside your notes, and in words whether both sides are heard. It stays at the newest words and lights the phrase said last; scroll up to read back, and "Latest" returns. ⌘↩ marks the moment with a star; the minutes give starred moments priority. "Copy a line asking for consent" puts a sentence for the chat of the call on the clipboard, in the language of the minutes.

**Two tracks.** Your microphone and everybody else (system audio) are recorded separately, so the app always knows what you said.

**It keeps the recording.** Microphone and system audio are opened again after a change of headphones or a nap of the Mac. A crash or a full disk costs nothing that was recorded, and whatever is missing is noted in the meeting.

**It stops by itself** after the call, once nobody speaks. The pill says so and counts down; "Keep recording" goes on.

## Recording by itself

Settings → General → **Record Google Meet by itself** starts a recording five seconds after you join; the countdown can be cancelled. "Other apps and services" below it sets Teams, Zoom, Slack and the rest to ask, always record or never ask. The card's menu offers the same for the service of the call.

To know that a tab is a meeting, Quorum needs the [browser extension](#names-from-web-calls) or macOS's permission to read the tabs of that browser, which macOS asks for once. Safari has no extension and always needs the permission. When Quorum reads the tabs, recording may already start on the page before the call, where the microphone is in use.

> [!NOTE]
> The others in the call do not see that you record. Tell them.

## Names from web calls

Settings → General → "Speaker names in web calls", then open `chrome://extensions`, turn on Developer mode and drag the folder Quorum shows onto that page. It works in Chrome, Dia, Arc, Edge and Brave, in Google Meet, Microsoft Teams on the web (work and personal) and the Zoom web client. It passes names, and who is speaking, only to the app on the same Mac, through a socket file only your user can open. Version 1.2 of the extension reloads itself after an update of Quorum; coming from 1.1, click its reload arrow once.

A name is sent only when the page says so: the sound meter or speaking mark of a tile, the participants panel, live captions when you turned them on, or, in Meet and Teams, the audio stream once it has been heard together with one person's tile. The last two keep working while the tab is hidden; without them a hidden tab shows little, so keep it in sight or turn captions on. Settings shows what the extension sees; "Copy diagnosis" gives numbers and versions, no names, for reporting a changed page.

## Names for meetings

Turn on "Take names from browser tabs" (Safari, Chrome and browsers built on Chrome) or "Take names from Calendar" to name a recording after the meeting.

## Importing a recording

File → Import audio or video (⌘O), or drop files on the window: m4a, mp3, wav, mp4, mov and whatever else macOS plays. The file name becomes the title; the recording date in the file, else the file's own date, becomes the date of the meeting. It is then treated like a meeting recorded in a room and goes through the same steps as your own recordings.

## Adding and merging

Right-click a meeting, or use the button in its toolbar or the File menu:

| | |
|---|---|
| **Continue recording** | Records a new part and puts it after the old one when you stop |
| **Add an audio file…** | Puts a file at the end |
| **Merge with…** | Joins it with other meetings, oldest first. ⌘-click or ⇧-click several meetings in the list to merge them at once |

Sound, transcript, notes and speakers go on one timeline, and new minutes are written over the whole. The originals move to the Trash only once the joined recording is complete; if the app ends in between, nothing is lost.
