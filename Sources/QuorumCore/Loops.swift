import Foundation

/// Speech models sometimes get stuck and write the same few words over and over, mostly where several people or a noisy room are heard
/// at once. Everything said in the rest of that piece is then lost.
public enum Loops {
    /// Longest group of words that is looked for, and how often it has to follow itself.
    static let longest = 6, repeats = 5
    /// Nobody says more words in a second. What repeats more slowly may be real: "không không không không không" is a number.
    static let fastest = 6.0

    /// The words that only repeat the group before them.
    static func extra(_ keys: [String]) -> IndexSet {
        var out = IndexSet(), from = 0
        while from < keys.count {
            var end = from
            for size in 1...longest where from + size * repeats <= keys.count {
                var i = from + size
                while i < keys.count, keys[i] == keys[i - size] { i += 1 }
                guard i - from >= size * repeats, !keys[from].isEmpty else { continue }
                out.insert(integersIn: from + size..<i)
                end = i
                break
            }
            from = max(end, from + 1)
        }
        return out
    }

    /// Hears `part` of `audio` with `engine`, which returns words timed from the start of what it is given and whether it gave up before
    /// the end. A piece that got stuck is cut where it is quietest and heard again, down to a few seconds. What still repeats there faster
    /// than anybody speaks is written once. The words come timed from the start of `audio`.
    public static func hear(_ audio: [Int16], _ part: Range<Int>, depth: Int = 3, _ engine: (ArraySlice<Int16>) throws -> (words: [SpokenWord], gaveUp: Bool)) rethrows -> [SpokenWord] {
        let (words, gaveUp) = try engine(audio[part]), extra = extra(words.map { Align.key($0.text) }), seconds = Double(part.count) / Double(sampleRate)
        if gaveUp || !extra.isEmpty, seconds > 3, depth > 0 {
            let cut = SpeechMap.quietest(audio, in: part.lowerBound + part.count / 3..<part.upperBound - part.count / 3)
            return try hear(audio, part.lowerBound..<cut, depth: depth - 1, engine) + hear(audio, cut..<part.upperBound, depth: depth - 1, engine)
        }
        let isReal = Double(words.count) <= seconds * fastest, offset = Double(part.lowerBound) / Double(sampleRate)
        return words.enumerated().filter { isReal || !extra.contains($0.offset) }.map { SpokenWord($1.text, $1.t0 + offset, $1.t1 + offset) }
    }
}
