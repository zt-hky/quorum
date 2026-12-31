import Foundation

/// A meeting as a page of Notion, in Notion-flavored Markdown: when and who in one grey line, the summary set apart, a sign before each
/// section, days as Notion's own dates, and the transcript folded away at the end.
extension Markdown {
    static func notion(_ meeting: Meeting, minutes: Minutes?, transcript: Transcript?) -> String {
        let people = meeting.attendees(transcript)
        let facts: [String?] = [meeting.startedAt.long, length(inWords: meeting.duration), meeting.app, people.isEmpty ? nil : people.joined(separator: ", ")]
        var parts = ["<p color=\"gray\">\(escape(facts.compactMap(\.self).joined(separator: " · ")))</p>"]

        var blocks = minutes?.body ?? []
        if let from = blocks.firstIndex(where: { $0.part == .summary }) {
            let to = blocks[(from + 1)...].firstIndex { $0.kind == .title || $0.kind == .heading } ?? blocks.endIndex
            let summary = joined(body(Array(blocks[(from + 1)..<to]), flavor: .notion))
            if !summary.isEmpty {
                blocks.removeSubrange(from..<to)
                parts.append("<callout icon=\"📝\" color=\"gray_bg\">\n\(summary)\n</callout>")
            }
        }
        parts.append(joined(body(blocks, flavor: .notion)))

        let notes = meeting.notes.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.allSatisfy(\.isWhitespace) }
        // Each line stands alone: in Markdown a single line break would run them together.
        if !notes.isEmpty { parts.append((["## \(sign(.notes))\(tr("Notes"))"] + notes.map(note)).joined(separator: "\n\n")) }
        if let transcript, !transcript.turns.isEmpty {
            parts.append("<toggle heading=\"h2\">\n\(sign(.transcript))\(tr("Transcript"))\n\n\(notionTranscript(meeting, transcript))\n</toggle>")
        }
        return parts.filter { !$0.isEmpty }.joined(separator: "\n\n") + "\n"
    }

    /// What was said, a paragraph for each time somebody has the word, with the name in a colour of its own.
    public static func notionTranscript(_ meeting: Meeting, _ transcript: Transcript) -> String {
        spoken(transcript.turns).map { turn in
            "<span color=\"\(color(of: turn.speaker))\">**\(escape(meeting.name(of: turn.speaker)))**</span> \(grey(clock(turn.t0))) \(escape(turn.text))"
        }.joined(separator: "\n\n")
    }

    /// Turns of one person that follow each other closely are one paragraph, as long as that stays readable.
    private static func spoken(_ turns: [Turn]) -> [(speaker: String, t0: Double, text: String)] {
        var out: [(speaker: String, t0: Double, text: String)] = [], end = 0.0
        for turn in turns {
            if let last = out.last, last.speaker == turn.speaker, turn.t0 - end < 20, last.text.count + turn.text.count < 700 {
                out[out.count - 1].text += " " + turn.text
            } else {
                out.append((turn.speaker, turn.t0, turn.text))
            }
            end = turn.t1
        }
        return out
    }

    static func sign(_ part: Output.Part?) -> String {
        switch part {
        case .decisions: "✅ "
        case .actions: "☑️ "
        case .topics: "💬 "
        case .questions: "❓ "
        case .notes: "✏️ "
        case .transcript: "🎙️ "
        case .summary, nil: ""
        }
    }

    static func grey(_ text: String) -> String { "<span color=\"gray\">\(text)</span>" }

    /// "[12:34] ★ price" as time, star and words.
    private static func note(_ line: String) -> String {
        guard let m = line.wholeMatch(of: #/\s*\[(\d+(?::\d\d){1,2})\]\s*(★?)\s*(.*)/#) else { return escape(line) }
        return [grey(String(m.1)), m.2.isEmpty ? "" : "⭐", escape(String(m.3))].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// As in the app: violet is the user, the others have their own.
    private static func color(of speaker: String) -> String {
        guard speaker != Speaker.me else { return "purple" }
        let others = ["orange", "green", "pink", "blue"]
        return others[(max(Int(speaker.dropFirst()) ?? 1, 1) - 1) % others.count]
    }

    private static func joined(_ lines: [String]) -> String { lines.joined(separator: "\n").trimmingCharacters(in: .newlines) }
}
