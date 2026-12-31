import Foundation

public enum Turns {
    /// Words of both tracks to readable turns. `micSpeakers` is set when several people share one microphone (no call audio).
    public static func build(mic: [SpokenWord], system: [SpokenWord], micSpeakers: [SpeakerSpan] = [],
                             systemSpeakers: [SpeakerSpan] = []) -> [Turn] {
        let theirs = split(system, systemSpeakers, fallback: Speaker.remote(1))
        let mine = split(mic, micSpeakers, fallback: Speaker.me)
        return join((dropEcho(mine, of: system) + theirs).sorted { ($0.t0, $0.t1) < ($1.t0, $1.t1) })
    }

    /// Turns of one speaker that follow each other closely become one.
    static func join(_ turns: [Turn]) -> [Turn] {
        var out: [Turn] = []
        for turn in turns {
            if let last = out.last, last.speaker == turn.speaker, turn.t0 - last.t1 < 2.5, turn.t1 - last.t0 < 90 {
                out[out.count - 1].text += " " + turn.text
                out[out.count - 1].starts += turn.starts
                out[out.count - 1].t1 = max(last.t1, turn.t1)
            } else {
                out.append(turn)
            }
        }
        for i in out.indices { out[i].id = i }
        return out
    }

    private static func split(_ words: [SpokenWord], _ spans: [SpeakerSpan], fallback: String) -> [Turn] {
        var speakers = speakerOfEachWord(words, spans)
        // One word between two of another speaker is a diarization flicker, not an interjection.
        if speakers.count > 2 {
            for i in 1..<speakers.count - 1 where speakers[i - 1] == speakers[i + 1] { speakers[i] = speakers[i - 1] }
        }
        var turns: [Turn] = [], from = 0
        for i in words.indices {
            let last = i == words.count - 1
            guard last || speakers[i + 1] != speakers[i] || words[i + 1].t0 - words[i].t1 > 1.2 else { continue }
            let name = speakers[i].map(Speaker.remote) ?? fallback
            turns.append(Turn(speaker: name, words: Array(words[from...i])))
            from = i + 1
        }
        return turns
    }

    private static func speakerOfEachWord(_ words: [SpokenWord], _ spans: [SpeakerSpan]) -> [Int?] {
        guard !spans.isEmpty else { return Array(repeating: nil, count: words.count) }
        let spans = spans.sorted { $0.t0 < $1.t0 }
        var first = 0
        return words.map { w in
            // Spans are short next to a meeting; everything that ended 30 s ago is out of reach.
            while first < spans.count - 1, spans[first].t1 < w.t0 - 30 { first += 1 }
            var best = spans[first].speaker, bestScore = -Double.infinity
            for s in spans[first...] {
                if s.t0 > w.t1 + 30 { break }
                // Overlap when positive, distance when negative.
                let score = min(s.t1, w.t1) - max(s.t0, w.t0)
                if score > bestScore { (best, bestScore) = (s.speaker, score) }
            }
            return best
        }
    }

    /// Without headphones the microphone also hears the other side. Whatever repeats what the call audio says at that moment is
    /// dropped: whole turns, and stretches of a turn in which the user talked as well. Short ones ("vâng", "ok") go only when long
    /// ones prove that there is echo at all.
    static func dropEcho(_ mine: [Turn], of system: [SpokenWord]) -> [Turn] { own(mine, of: system).turns.flatMap(\.self) }

    /// The user's own words in each turn, and whether the microphone hears the other side at all.
    static func ownWords(_ mine: [Turn], of system: [SpokenWord]) -> ([[String]], hasEcho: Bool) {
        let (turns, hasEcho) = own(mine, of: system)
        return (turns.map { $0.flatMap { $0.words.map(String.init) } }, hasEcho)
    }

    private static func own(_ mine: [Turn], of system: [SpokenWord]) -> (turns: [[Turn]], hasEcho: Bool) {
        guard !system.isEmpty else { return (mine.map { [$0] }, false) }
        let keys = system.map { Align.key($0.text) }
        let echoed = mine.map { turn -> [Bool] in
            let own = turn.words.map(Align.key)
            let near = system.indices.filter { system[$0].t1 > turn.t0 - 1 && system[$0].t0 < turn.t1 + 1 }.map { keys[$0] }
            var hit = [Bool](repeating: false, count: own.count)
            for case let (i?, j?) in Align.pairs(own, near) where own[i] == near[j] && !own[i].isEmpty { hit[i] = true }
            return hit
        }
        func share(_ i: Int) -> Double { Double(echoed[i].count(where: \.self)) / Double(max(echoed[i].count, 1)) }
        let long = mine.indices.filter { echoed[$0].count >= 5 }
        let echo = long.filter { share($0) >= 0.6 }
        let hasEcho = !echo.isEmpty && echo.count * 4 >= long.count
        return (mine.indices.map { i -> [Turn] in
            guard echoed[i].count >= 5 else { return hasEcho && share(i) > 0.99 ? [] : [mine[i]] }
            return share(i) >= 0.6 ? [] : cut(mine[i], stretches(echoed[i]))
        }, hasEcho)
    }

    /// Runs of repeated words, long enough that two people do not say them at once by chance. The engine may hear a word of the
    /// echo differently, so single misses inside a run belong to it.
    private static func stretches(_ hit: [Bool]) -> [Range<Int>] {
        var out: [Range<Int>] = [], from: Int?, last = 0, hits = 0
        for i in 0...hit.count {
            if i < hit.count, hit[i] {
                if from == nil { (from, hits) = (i, 0) }
                hits += 1
                last = i
            } else if let start = from, i == hit.count || i - last > 2 {
                if hits >= 6, hits * 4 >= (last + 1 - start) * 3 { out.append(start..<last + 1) }
                from = nil
            }
        }
        return out
    }

    private static func cut(_ turn: Turn, _ gone: [Range<Int>]) -> [Turn] {
        guard !gone.isEmpty else { return [turn] }
        let words = turn.words, n = words.count
        func piece(_ r: Range<Int>) -> Turn? {
            guard !r.isEmpty else { return nil }
            return Turn(speaker: turn.speaker, words: r.map { i in
                SpokenWord(String(words[i]), turn.starts[i], i + 1 < n ? turn.starts[i + 1] : turn.t1)
            })
        }
        let edges = [0] + gone.flatMap { [$0.lowerBound, $0.upperBound] } + [n]
        return stride(from: 0, to: edges.count, by: 2).compactMap { piece(edges[$0]..<edges[$0 + 1]) }
    }

    /// Engines that only time whole segments: spread the words over the segment by their length.
    public static func words(of text: String, t0: Double, t1: Double) -> [SpokenWord] {
        let parts = text.split(whereSeparator: \.isWhitespace)
        let total = Double(parts.reduce(0) { $0 + $1.count + 1 })
        var at = t0
        return parts.map { p in
            let end = at + (t1 - t0) * Double(p.count + 1) / total
            defer { at = end }
            return SpokenWord(String(p), at, end)
        }
    }
}

extension Transcript {
    /// Two speakers that are one person.
    public mutating func merge(_ speaker: String, into other: String) {
        guard turns.contains(where: { $0.speaker == speaker }) else { return }
        for i in turns.indices where turns[i].speaker == speaker { turns[i].speaker = other }
        turns = Turns.join(turns)
    }
}
