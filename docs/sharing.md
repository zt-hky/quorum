# Sharing and outputs

[Documentation](README.md)

Settings → Share lists the places the minutes go. Each one is sent from the meeting's Share menu, or by itself after processing. The line under the meeting's name says where it went and what failed, with a button to try again. Sending again updates what was made before. By itself each output gets a meeting once, and only when its minutes are there or none were asked for.

| Output | Notes |
|---|---|
| Notion | "Sign in with Notion" (through Notion's MCP server, no token to create), then search for the page or database. A personal access token can be pasted instead. The page has the summary, decisions, tasks with their dates, topics and your notes; the whole transcript is folded away at its end. |
| Apple Notes | A note you edited is left alone and a new one is made. |
| Apple Reminders | One item per task, with its day when the minutes name one. |
| Markdown folder | Optionally with front matter for Obsidian. |
| Custom API request | A webhook or callback, with ready-made ones for Slack, Microsoft Teams (Workflows webhook), Telegram and Zalo Bot. |
| Shell command | Your own script. |

For tasks in other apps (Jira, Todoist, Linear…), point a webhook at n8n, Zapier or your own script.

## Your other devices

Settings → Share → Sync keeps the meetings of the Mac and of the iPhone the same, through a folder in iCloud Drive: [how to set it up](iphone.md#sync-with-the-mac).

## Steps

A request and a command can be called at three steps, each once for a meeting:

| Event | When | What is there |
|---|---|---|
| `recording.finished` | a recording ends, a file is imported, a cut recording is recovered | title, time and notes; for a request optionally the recording |
| `transcript.ready` | the speech is transcribed, before the minutes are written | the transcript |
| `minutes.ready` | the minutes are written | everything chosen under "What to send" |

## Custom API request

Secrets are kept in the Keychain; `http://` is accepted only on your own network. Network errors, 408, 429 and 5xx are tried again after 5 s, 30 s and 2 min. Signing follows [Standard Webhooks](https://www.standardwebhooks.com).

With "Send the recording along" the request is a `multipart/form-data` form: `payload` has the body, `file` an M4A of both sides (about 14 MB for an hour). A command, and a request to this Mac, get the paths of the two tracks on disk in `audio`.

The body is everything as JSON (`schema_version`, `event`, `meeting`, `minutes`, `transcript`, `markdown`, `audio`; `meeting` has `id`, `title`, `startedAt`, `duration`, `app`, `speakerNames` and `notes`), or your own JSON or text with placeholders. Between quotes a value is escaped as text; on its own, `{{actions}}` inserts JSON.

| Placeholders | |
|---|---|
| Meeting | `{{event}}` `{{id}}` `{{title}}` `{{date}}` `{{date.iso}}` `{{duration}}` `{{attendees}}` `{{link}}` `{{meeting.json}}` |
| Minutes | `{{summary}}` `{{decisions}}` `{{actions}}` `{{questions}}` `{{minutes.markdown}}` `{{minutes.text}}` `{{minutes.html}}` `{{minutes.json}}` |
| Transcript | `{{transcript.text}}` `{{transcript.json}}` |
| Yours | `{{secret.name}}` `{{config.name}}` |

Filters: `|truncate:200`, `|json` and `|slack`.

```json
{"text": "{{title}}\n{{summary|truncate:500}}", "tasks": {{actions}}}
```

## Shell command

The command runs in `zsh` with the JSON on stdin and these variables. It may run for up to 10 minutes.

| Variable | Contents |
|---|---|
| `QUORUM_JSON` | Path of the JSON file |
| `QUORUM_MARKDOWN` | Path of the Markdown file |
| `QUORUM_AUDIO_MIC`, `QUORUM_AUDIO_SYSTEM` | Paths of the two tracks |
| `QUORUM_EVENT` | The step, as above |
| `QUORUM_MEETING` | The meeting's ID |
| `QUORUM_TITLE` | The meeting's title |

## Links

| Link | Does |
|---|---|
| `quorum://record` | Asks in the panel, then records |
| `quorum://stop` | Asks in the panel, then stops |
| `quorum://open?id=last` | Opens a meeting, `last` or its ID |
| `quorum://process?id=last&engines=cohere-2&writers=ollama` | Runs engines and writers on a meeting |

Any app or web page can open such a link, so `record` and `stop` ask in the panel first, and `process` runs only what works on this Mac or is switched on for automatic use; for another online AI Quorum asks.
