import Foundation

#if os(macOS)
/// Runs the user's own command with the minutes: JSON on stdin, file paths in the environment.
public enum ShellCommand {
    public static func run(_ command: String, json: Data, markdown: String, title: String, more: [String: String] = [:], limit: Duration = .seconds(600)) async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "quorum-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let jsonFile = folder.appending(path: "meeting.json"), markdownFile = folder.appending(path: "meeting.md")
        let log = folder.appending(path: "output.log")
        try json.write(to: jsonFile)
        try Data(markdown.utf8).write(to: markdownFile)
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let output = try FileHandle(forWritingTo: log)

        let process = Process()
        process.executableURL = URL(filePath: "/bin/zsh")
        process.arguments = ["-lc", command]
        process.environment = ProcessInfo.processInfo.environment.merging(more) { _, new in new }.merging([
            "QUORUM_JSON": jsonFile.path, "QUORUM_MARKDOWN": markdownFile.path, "QUORUM_TITLE": title,
        ]) { _, new in new }
        process.standardInput = try FileHandle(forReadingFrom: jsonFile)
        process.standardOutput = output
        process.standardError = output
        // Waited for without a thread: a command may take minutes.
        let (ended, end) = AsyncStream.makeStream(of: Never.self)
        process.terminationHandler = { _ in end.finish() }
        try process.run()
        let hasEnded = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await _ in ended {}
                return !Task.isCancelled
            }
            group.addTask {
                try? await Task.sleep(for: limit)
                return false
            }
            defer { group.cancelAll() }
            return await group.next()!
        }
        guard hasEnded else {
            process.terminate()
            try Task.checkCancellation()
            throw ServiceError(tr("The command ran for more than 10 minutes and was stopped."))
        }
        guard process.terminationStatus == 0 else {
            let text = (try? String(contentsOf: log, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw ServiceError(tr("The command ended with code \(process.terminationStatus). \(text.suffix(300))"))
        }
    }
}
#endif
