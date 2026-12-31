# AI apps (MCP)

[Documentation](README.md)

`Quorum.app/Contents/MacOS/quorum-mcp` is a local [MCP](https://modelcontextprotocol.io) server over stdio with five read-only tools. It works while Quorum is closed, never gives out audio or voiceprints and writes nothing.

> [!IMPORTANT]
> What the AI reads is sent to its service, so it leaves your Mac. With "Nothing leaves this Mac" on, every tool call is refused.

## Set it up

Settings → Share → "Let an AI app read my meetings (MCP)" copies the setup. For Claude Code, run in Terminal (with the path of your copy of the app):

```bash
claude mcp add --scope user quorum -- '/Applications/Quorum.app/Contents/MacOS/quorum-mcp'
```

For Claude Desktop and other clients, paste into the app's MCP settings file, then restart it:

```json
{
  "mcpServers": {
    "quorum": { "command": "/Applications/Quorum.app/Contents/MacOS/quorum-mcp" }
  }
}
```

## Tools

| Tool | Arguments | Returns |
|---|---|---|
| `list_meetings` | `from`, `to` (YYYY-MM-DD), `query` (words in title, notes or a speaker's name), `limit` (50) | Meetings, newest first |
| `search_transcripts` | `query` (required), `from`, `to`, `limit` (20) | Turns that hold all words of the query; Vietnamese may be typed without tone marks |
| `get_minutes` | `id` (required) | Minutes as Markdown: summary, decisions, tasks, topics, open questions, your notes |
| `get_transcript` | `id` (required), `from`, `to` (mm:ss or h:mm:ss) | Transcript with times and names; a long one comes in parts |
| `list_action_items` | `owner`, `open_only`, `from`, `to`, `limit` (100) | Tasks from the minutes of all meetings |

`limit` is at most 500. The server speaks the protocol 2026-07-28 and, for clients that start with `initialize`, the earlier revisions.
