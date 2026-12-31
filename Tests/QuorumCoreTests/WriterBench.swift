import Foundation
import Testing
@testable import QuorumCore

/// Compares models on this Mac on the made-up meetings in `Tests/Writers`. Runs only when asked, because it loads models of several GB:
/// `QUORUM_BENCH=http://127.0.0.1:11434 QUORUM_BENCH_MODELS=qwen3.5:9b,gemma4:12b QUORUM_BENCH_OUT=/tmp/bench scripts/test.sh --filter WriterBench`
/// `QUORUM_BENCH_TERMS=no` leaves the search for keywords out of the prompt, `QUORUM_BENCH_CASES` is another folder of meetings.
/// Minutes that are in the folder already are not written again, so a run can be stopped and gone on with; `results.tsv` there has the scores.
@Suite struct WriterBench {
    /// One file: what must come back out, then the transcript.
    struct Case {
        var name: String, kind: String, meeting: Meeting, transcript: Transcript
        /// Each fact is one or more spellings of the same thing.
        var facts: [[String]] = [], names: [[String]] = [], terms: [[String]] = []
        /// Words of a task, with the person who took it.
        var owners: [(owner: String, words: [String])] = []
        /// What was never said, or was said and then changed.
        var never: [String] = []

        init(_ file: URL) throws {
            let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
            func field(_ name: String) -> String { lines.first { $0.hasPrefix("# \(name):") }.map { $0.dropFirst(name.count + 3).trimmingCharacters(in: .whitespaces) } ?? "" }
            func list(_ name: String) -> [[String]] { field(name).components(separatedBy: " | ").map { $0.components(separatedBy: ", ") }.filter { $0 != [""] } }
            name = file.deletingPathExtension().lastPathComponent
            kind = field("kind")
            (facts, terms, never) = (list("facts"), list("terms"), list("never").flatMap { $0 })
            names = field("names").contains(" | ") ? list("names") : list("names").flatMap { $0 }.map { [$0] }
            owners = field("owner").components(separatedBy: " | ").compactMap { part in
                let sides = part.components(separatedBy: " = ")
                return sides.count == 2 ? (sides[0], sides[1].components(separatedBy: ", ")) : nil
            }
            var turns: [Turn] = [], speakers: [String] = []
            for line in lines where line.hasPrefix("[") {
                let time = seconds(ofClock: String(line.prefix(7)))!, rest = line.dropFirst(8), colon = rest.firstIndex(of: ":")!
                let speaker = String(rest[..<colon])
                if !speakers.contains(speaker) { speakers.append(speaker) }
                var turn = Turn(speaker: "s\(speakers.firstIndex(of: speaker)! + 1)", words: Turns.words(of: String(rest[rest.index(colon, offsetBy: 2)...]), t0: time, t1: time + 5))
                turn.id = turns.count
                turns.append(turn)
            }
            transcript = Transcript(engineID: "x", engineName: "x", seconds: 1, turns: turns)
            meeting = Meeting(id: name, title: field("title"), startedAt: try Date(field("date"), strategy: .iso8601), app: nil)
            meeting.duration = turns.last!.t0 + 10
            for (i, speaker) in speakers.enumerated() { meeting.speakerNames["s\(i + 1)"] = speaker }
        }
    }

    private static let environment = ProcessInfo.processInfo.environment

    @Test(.enabled(if: environment["QUORUM_BENCH"] != nil), .timeLimit(.minutes(60))) func compare() async throws {
        let folder = Self.environment["QUORUM_BENCH_CASES"].map { URL(filePath: $0) }
            ?? URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Writers")
        var brief = MinutesWriter.Brief(language: "vi")
        brief.asksTerms = Self.environment["QUORUM_BENCH_TERMS"] != "no"
        let out = URL(filePath: Self.environment["QUORUM_BENCH_OUT"] ?? "/tmp/quorum-bench")
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "txt" }
        let cases = try files.sorted { $0.path < $1.path }.map(Case.init)
        var table = ""
        for model in (Self.environment["QUORUM_BENCH_MODELS"] ?? "").split(separator: ",").map(String.init) {
            var provider = LLMProvider.local
            (provider.baseURL, provider.model) = (Self.environment["QUORUM_BENCH"]!, model)
            for c in cases {
                let file = out.appending(path: "\(c.name)-\(model.replacing(":", with: "-")).json")
                let run: MinutesRun
                do {
                    if let done = try? Data(contentsOf: file) { run = try JSONDecoder().decode(MinutesRun.self, from: done) } else {
                        run = try await LLMClient().writeMinutes(provider, key: "", transcript: c.transcript, meeting: c.meeting, brief: brief)
                    }
                } catch {
                    print("\(model)\t\(c.name)\tFAILED\t\(error.localizedDescription)")
                    continue
                }
                let text = Markdown.document(c.meeting, minutes: run.minutes, transcript: nil)
                try Data(text.utf8).write(to: file.deletingPathExtension().appendingPathExtension("md"))
                try JSONEncoder().encode(run).write(to: file)
                func found(_ list: [[String]]) -> String {
                    let missing = list.filter { !$0.contains { text.localizedCaseInsensitiveContains($0) } }
                    return "\(list.count - missing.count)/\(list.count)" + (missing.isEmpty ? "" : " -[\(missing.map { $0[0] }.joined(separator: "; "))]")
                }
                let owned = c.owners.map { rule in
                    run.minutes.actions.contains { a in a.owner?.contains(rule.owner) == true && rule.words.contains { a.task.localizedCaseInsensitiveContains($0) } }
                }
                table += [model, c.name, "\(run.seconds) s", "in \(run.inputTokens ?? 0) out \(run.outputTokens ?? 0)", "kind \(run.minutes.kind?.rawValue ?? "-")/\(c.kind)",
                       "names \(found(c.names))", "facts \(found(c.facts))", "terms \(found(c.terms))", "owners \(owned.count(where: \.self))/\(owned.count)",
                       "wrong \(c.never.filter { text.contains($0) })", "actions \(run.minutes.actions.count) dated \(run.minutes.actions.compactMap(\.dueDate).count)"].joined(separator: "\t") + "\n"
                try Data(table.utf8).write(to: out.appending(path: "results.tsv"))
            }
        }
    }
}
