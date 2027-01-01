# Architecture

[Documentation](README.md)

For developers. To build and test, see [CONTRIBUTING](../CONTRIBUTING.md).

## Modules

```mermaid
flowchart TD
    app["Sources/Quorum<br/>the app, SwiftUI"]
    mcp["Sources/quorum-mcp<br/>MCP server"]
    core["Sources/QuorumCore<br/>logic without UI, tested"]
    tc["Vendor/TranscribeCpp<br/>binding of transcribe.cpp"]
    fa["Vendor/FluidAudio<br/>NeuralSpeech"]
    ext["extension/<br/>browser extension"]
    app --> core
    app --> tc
    app --> fa
    mcp --> core
    ext -. local socket .-> app
```

| Part | What it is |
|---|---|
| `Sources/QuorumCore` | The logic without UI: library on disk, pipelines, outputs, settings, MCP protocol. Swift 6 mode. Has the tests. |
| `Sources/Quorum` | The app. Swift 5 mode. `Theme.swift` holds colours, spacing and motion; `OlderMacs.swift` stands in for SwiftUI an older macOS does not have. |
| `Sources/quorum-mcp` | The [MCP server](mcp.md). |
| `extension` | Speaker names from web calls. |
| `Vendor/TranscribeCpp` | The Swift binding of [transcribe.cpp](https://github.com/handy-computer/transcribe.cpp) 0.6.0, unchanged. |
| `Vendor/FluidAudio` | The few parts of [FluidAudio](https://github.com/FluidInference/FluidAudio) 0.18.8 (Apache 2.0) that run two models on the Neural Engine, rewritten to be small; see its `NOTICE`. |

The voiceprint model is WeSpeaker ResNet34 in the Core ML form of [FluidInference](https://huggingface.co/FluidInference/speaker-diarization-coreml) (CC BY 4.0).

## From sound to minutes

```mermaid
flowchart LR
    call[Call starts] --> rec[Record two tracks<br/>mic and system]
    imp[Imported file] --> asr
    rec --> asr[Speech to text<br/>cut at pauses]
    rec --> spk[Tell speakers apart<br/>match saved voices]
    asr --> tr[Transcript]
    spk --> tr
    tr --> wr[Writer<br/>Ollama or online AI]
    wr --> min[Minutes]
    min --> out[Outputs]
```

Every result is a file in the meeting's folder ([layout](privacy.md#where-your-data-is)). Requests to other machines are made in one place (`Sources/QuorumCore/Clients.swift`), so "Nothing leaves this Mac" and the ledger hold there.

## Sync

`Sources/QuorumCore/Sync.swift` compares each meeting's files in the library, in the shared folder and as both sides last agreed (`sync.json`). What changed on one side goes to the other; what changed on both is merged field by field, and a losing edit of a transcript or of minutes stays as a version. A deletion is a file of its own that lists what the deleting device knew: a missing file never deletes anything. Every write compares and writes in one step, so an edit made meanwhile is kept for the next run.

## Tests

- `scripts/test.sh` runs the tests of `QuorumCore` on a Mac; `scripts/test.sh --filter <Suite>` runs one suite.
- `bun test ./Tests/Extension` runs the extension in a real Chromium against copies of the pages.
- `Tests/Version02` holds files of an old version; old saved files must still decode.
- `Tests/Writers` holds the meetings the writers are measured on (`QUORUM_BENCH`, see `WriterBench.swift`).
- `Tests/Demo` holds the sample meetings the screens are drawn from.

## Debug environment variables

Only debug builds read these, except `QUORUM_ROOT` for the library.

| Variable | Does |
|---|---|
| `QUORUM_ROOT=<folder>` | Uses that folder instead of `~/Library/Application Support/Quorum` |
| `QUORUM_SNAPSHOT=<folder>` | Draws the main screens to PNG files and quits |
| `QUORUM_SNAPSHOT_ONLY=main\|setup\|panel` | Draws one part |
| `QUORUM_ONLY=minutes,find` | Draws those pages of the main window |
| `QUORUM_LOOK=light\|dark` | One appearance |
| `QUORUM_PANEL=<file>` | Walks the floating panel through its states |
| `QUORUM_LYRICS=<file>` | Times and checks the transcript page with 1,500 turns |
| `QUORUM_EDITOR=<file>` | Types into the real editor of the minutes and checks what it made |
| `QUORUM_JOIN=<id>,<id>` | Merges those meetings and quits |
| `QUORUM_DOWNLOAD=<model id>` | Starts that download |
| `QUORUM_PROCESS=<meeting id>` | Processes that meeting with the settings and quits |
| `QUORUM_VOICES=<folder>` | Writes the voiceprint of every WAV there |
| `QUORUM_BENCH=<job>` | Measures the speech side without a window (`SpeechBench.swift`) |

`scripts/screens.sh <folder>` has a debug build in `dist/` draw its screens in both languages; `scripts/pictures.sh <folder>` turns them into the pictures of these pages.

## Releases

See [CONTRIBUTING](../CONTRIBUTING.md#releasing).
