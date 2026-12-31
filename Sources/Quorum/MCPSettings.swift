import AppKit
import QuorumCore
import SwiftUI

/// How to let an AI app on this Mac read the meetings, through the `quorum-mcp` program inside Quorum.app.
struct MCPSettings: View {
    private var command: String { Bundle.main.url(forAuxiliaryExecutable: "quorum-mcp")?.path ?? "quorum-mcp" }

    var body: some View {
        Section {
            DisclosureGroup {
                row(tr("Claude Desktop and other apps"), tr("Paste into the app's MCP settings file, then restart the app.")) {
                    let server = ["mcpServers": ["quorum": ["command": command]]]
                    let data = try! JSONSerialization.data(withJSONObject: server, options: [.prettyPrinted, .withoutEscapingSlashes])
                    return String(decoding: data, as: UTF8.self)
                }
                row("Claude Code", tr("Run the command in Terminal.")) {
                    "claude mcp add --scope user quorum -- '\(command.replacingOccurrences(of: "'", with: "'\\''"))'"
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("Let an AI app read my meetings (MCP)"))
                    Text(tr("What it reads goes to its service and leaves this Mac."))
                        .font(.small).foregroundStyle(.secondary)
                }
                .help(tr("It can search and read your meetings and minutes, never the audio or voices. What it reads is sent to its service, so it leaves this Mac."))
            }
        }
    }

    private func row(_ name: String, _ help: String, _ text: @escaping () -> String) -> some View {
        LabeledContent {
            CopyButton(text: text)
        } label: {
            Text(name)
            Text(help)
        }
    }
}

private struct CopyButton: View {
    let text: () -> String
    @State private var copied = false

    var body: some View {
        Button(copied ? tr("Copied") : tr("Copy setup")) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text(), forType: .string)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(2))
                copied = false
            }
        }
    }
}
