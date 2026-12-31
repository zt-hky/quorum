import Foundation
import QuorumCore

// An MCP server over stdio: one JSON-RPC message per line. It only reads the library, so it works while Quorum is closed.
// Dates and headings in one language, the app's: it saves its choice where this program, part of the same bundle, reads it.
L10n.use("")
let ownRoot = ProcessInfo.processInfo.environment["QUORUM_ROOT"].map { URL(filePath: $0) }
let server = MCPServer(library: Library(reading: ownRoot ?? Library.standardRoot), version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0") {
    // The settings of the app, or of a debug run with a library of its own.
    let defaults = ownRoot == nil ? UserDefaults.standard : UserDefaults(suiteName: "vn.io.kyng.quorum.debug")
    return AppSettings.load(defaults?.data(forKey: "settings")).nothingLeaves
}
while let line = readLine() {
    if let reply = server.reply(to: Data(line.utf8)) { FileHandle.standardOutput.write(reply + [UInt8(ascii: "\n")]) }
}
