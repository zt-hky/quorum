import Foundation

public enum Subtitles {
    struct Cue: Equatable {
        var speaker: String
        var t0: Double
        var t1: Double
        var text: String
    }

    /// Turns run up to a minute and a half; a subtitle is at most two short lines, on screen for a few seconds.
    static func cues(_ transcript: Transcript, _ meeting: Meeting) -> [Cue] {
        transcript.turns.sorted { $0.t0 < $1.t0 }.flatMap { turn -> [Cue] in
            let words = turn.words, starts = turn.starts, name = meeting.name(of: turn.speaker)
            var groups: [Range<Int>] = [], from = 0, length = 0
            for i in words.indices {
                if i > from, length + words[i].count > 80 || starts[i] - starts[from] > 6 || starts[i] - starts[i - 1] > 2
                    || (length > 30 && ".?!…".contains(words[i - 1].last!)) {
                    groups.append(from..<i)
                    (from, length) = (i, 0)
                }
                length += words[i].count + 1
            }
            if from < words.count { groups.append(from..<words.count) }
            return groups.map { g in
                let next = g.upperBound < words.count ? starts[g.upperBound] : turn.t1
                // Gone two seconds after its last word began, so a pause is not filled with old text.
                let end = min(next, starts[g.upperBound - 1] + 2)
                return Cue(speaker: name, t0: starts[g.lowerBound], t1: max(end, starts[g.lowerBound] + 0.5),
                           text: words[g].joined(separator: " "))
            }
        }
    }

    /// "01:02:03,450"
    private static func time(_ t: Double) -> String {
        let ms = Int((max(t, 0) * 1000).rounded())
        return String(format: "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
    }

    public static func srt(_ transcript: Transcript, _ meeting: Meeting) -> String {
        cues(transcript, meeting).enumerated().map { i, c in
            "\(i + 1)\n\(time(c.t0)) --> \(time(c.t1))\n\(c.speaker): \(c.text)\n"
        }.joined(separator: "\n")
    }
}
