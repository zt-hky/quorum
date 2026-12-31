import Foundation

/// A sentence of a turn, the piece of a transcript that lights up while it is heard.
public struct Sentence: Hashable, Sendable {
    /// Where it stands in the turn's text, in characters and in UTF-16 units.
    public var range: Range<Int>
    public var utf16: Range<Int>
    /// From its first word to the next sentence, or the end of the turn.
    public var t0: Double
    public var t1: Double
}

extension Turn {
    /// The text cut at the ends of sentences. A long stretch without one is cut at a comma, or else after some words, so that
    /// what lights up stays small enough to follow.
    public var sentences: [Sentence] {
        let words = places()
        guard !words.isEmpty else { return [] }
        // A file edited by hand may have times that no longer fit the words.
        let fits = starts.count == words.count
        func start(_ word: Int) -> Double { fits ? starts[word] : t0 + (t1 - t0) * Double(word) / Double(words.count) }

        var cuts: [Int] = [], from = 0
        for i in words.indices where i == words.count - 1 || Self.endsSentence(words[i].text, before: words[i + 1].text) {
            while i - from + 1 > 28 {
                let comma = (from + 7..<from + 28).last { words[$0].text.last.map { ",;:".contains($0) } ?? false }
                from = (comma ?? from + 23) + 1
                cuts.append(from)
            }
            from = i + 1
            cuts.append(from)
        }

        var out: [Sentence] = [], first = 0
        out.reserveCapacity(cuts.count)
        for next in cuts {
            let head = words[first], tail = words[next - 1]
            out.append(Sentence(range: head.at..<tail.at + tail.text.count, utf16: head.utf16..<tail.utf16 + tail.text.utf16.count,
                                t0: max(start(first), out.last?.t0 ?? -.infinity), t1: 0))
            first = next
        }
        for i in out.indices { out[i].t1 = max(out[i].t0, i + 1 < out.count ? out[i + 1].t0 : t1) }
        return out
    }

    /// The words with where each begins.
    private func places() -> [(text: Substring, at: Int, utf16: Int)] {
        var out: [(text: Substring, at: Int, utf16: Int)] = []
        out.reserveCapacity(starts.count)
        var i = text.startIndex, at = 0, utf16 = 0
        var word: (from: String.Index, at: Int, utf16: Int)?
        while i < text.endIndex {
            let c = text[i]
            if c.isWhitespace {
                if let w = word { out.append((text[w.from..<i], w.at, w.utf16)) }
                word = nil
            } else if word == nil {
                word = (i, at, utf16)
            }
            at += 1
            utf16 += c.utf16.count
            text.formIndex(after: &i)
        }
        if let w = word { out.append((text[w.from...], w.at, w.utf16)) }
        return out
    }

    private static let titles: Set<String> = ["mr", "mrs", "ms", "dr", "prof", "st", "vs", "tp", "ts", "ths", "gs", "pgs", "bs"]

    /// A period ends nothing inside a number, after a title ("Dr.", "TP.") or when the next word goes on in lower case, as
    /// after "v.v.".
    private static func endsSentence(_ word: Substring, before next: Substring) -> Bool {
        var core = word
        while let last = core.last, "\"'”’)]}»".contains(last) { core.removeLast() }
        switch core.last {
        case "?", "!", "…": return true
        case ".":
            if core.hasSuffix("..") { return !(next.first?.isLowercase ?? false) }
            return !titles.contains(core.dropLast().lowercased()) && !(next.first?.isLowercase ?? false)
        default: return false
        }
    }
}

/// The sentences of a whole transcript by time, to find what is being said at a moment.
public struct Lyrics: Sendable {
    /// A turn by its place in the transcript, and one of its sentences.
    public struct Place: Hashable, Sendable {
        public var turn: Int
        public var sentence: Int
        public init(turn: Int, sentence: Int) {
            self.turn = turn
            self.sentence = sentence
        }
    }

    /// Those of each turn, in the order of the turns.
    public let sentences: [[Sentence]]
    /// All of them by the time they start.
    private let order: [Place]
    private let starts: [Double]
    /// Up to each one, the one that ends last.
    private let lasting: [Int]

    public init(_ turns: [Turn]) { self.init(sentences: turns.map(\.sentences)) }

    /// For a caller that cut the turns itself, which for a long meeting it does on all cores.
    public init(sentences: [[Sentence]]) {
        let all = sentences.enumerated().flatMap { turn, list in list.indices.map { Place(turn: turn, sentence: $0) } }
        let order = all.sorted {
            let a = sentences[$0.turn][$0.sentence].t0, b = sentences[$1.turn][$1.sentence].t0
            return a != b ? a < b : ($0.turn, $0.sentence) < ($1.turn, $1.sentence)
        }
        var lasting: [Int] = [], best = 0
        lasting.reserveCapacity(order.count)
        for (i, place) in order.enumerated() {
            if sentences[place.turn][place.sentence].t1 >= sentences[order[best].turn][order[best].sentence].t1 { best = i }
            lasting.append(best)
        }
        (self.sentences, self.order, self.lasting) = (sentences, order, lasting)
        starts = order.map { sentences[$0.turn][$0.sentence].t0 }
    }

    public subscript(_ place: Place) -> Sentence { sentences[place.turn][place.sentence] }

    /// The sentence that started last and is still being said; in a pause, the one that ended last; before the first word, none.
    /// When two voices overlap, the short one is shown while it lasts and then the long one again.
    public func place(at time: Double) -> Place? {
        var low = 0, high = starts.count
        while low < high {
            let middle = (low + high) / 2
            if starts[middle] <= time { low = middle + 1 } else { high = middle }
        }
        guard low > 0 else { return nil }
        var i = low - 1
        while i >= 0, self[order[lasting[i]]].t1 > time {
            if self[order[i]].t1 > time { return order[i] }
            i -= 1
        }
        return order[lasting[low - 1]]
    }
}
