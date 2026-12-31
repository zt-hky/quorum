import Foundation

public enum Align {
    /// Comparable form of a word: no case, no punctuation, and the tone mark moved to the end so "hoà" equals "hòa".
    public static func key(_ word: some StringProtocol) -> String {
        var letters = String.UnicodeScalarView(), tones = String.UnicodeScalarView()
        for u in word.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars {
            switch u.value {
            case 0x300, 0x301, 0x303, 0x309, 0x323: tones.append(u)
            default:
                if CharacterSet.alphanumerics.contains(u) || u.properties.generalCategory == .nonspacingMark { letters.append(u) }
            }
        }
        return String(letters) + String(tones)
    }

    /// Pairs of indices, in order; nil on one side means the word exists only on the other. Unequal pairs are substitutions.
    /// Runs of three words that occur once in both texts anchor the alignment, so an hour of speech needs no huge table.
    public static func pairs(_ a: [String], _ b: [String]) -> [(Int?, Int?)] {
        var out: [(Int?, Int?)] = []
        out.reserveCapacity(max(a.count, b.count))
        var i = 0, j = 0
        for (x, y) in anchors(a, b) {
            table(a, i..<x, b, j..<y, into: &out)
            out.append((x, y))
            (i, j) = (x + 1, y + 1)
        }
        table(a, i..<a.count, b, j..<b.count, into: &out)
        return out
    }

    /// How many of `words` say the same as all of `start`: where a text that begins alike goes on.
    static func length(of start: [String], in words: [String]) -> Int {
        var row = Array(0...words.count)
        for (i, a) in start.enumerated() {
            var before = row[0]
            row[0] = i + 1
            for (j, b) in words.enumerated() {
                let cost = min(row[j + 1] + 1, row[j] + 1, before + (a == b ? 0 : 1))
                before = row[j + 1]
                row[j + 1] = cost
            }
        }
        // Of equally good places the one that keeps the number of words.
        return row.indices.min { (row[$0], abs($0 - start.count)) < (row[$1], abs($1 - start.count)) }!
    }

    static func anchors(_ a: [String], _ b: [String]) -> [(Int, Int)] {
        func unique(_ w: [String]) -> [[String]: Int] {
            var at: [[String]: Int] = [:]
            guard w.count >= 3 else { return at }
            for i in 0...(w.count - 3) { at[Array(w[i..<i + 3])] = at[Array(w[i..<i + 3])] == nil ? i : -1 }
            return at.filter { $0.value >= 0 }
        }
        let inB = unique(b)
        let common = unique(a).compactMap { gram, i in inB[gram].map { (i, $0) } }.sorted { $0.0 < $1.0 }
        // Longest increasing subsequence on the b side keeps only anchors that agree on the order.
        var tails: [Int] = [], previous = [Int](repeating: -1, count: common.count)
        for (n, pair) in common.enumerated() {
            var lo = 0, hi = tails.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if common[tails[mid]].1 < pair.1 { lo = mid + 1 } else { hi = mid }
            }
            if lo > 0 { previous[n] = tails[lo - 1] }
            if lo == tails.count { tails.append(n) } else { tails[lo] = n }
        }
        var chain: [(Int, Int)] = [], n = tails.last ?? -1
        while n >= 0 {
            chain.append(common[n])
            n = previous[n]
        }
        return chain.reversed()
    }

    /// Edit-distance alignment of two short stretches.
    private static func table(_ a: [String], _ ra: Range<Int>, _ b: [String], _ rb: Range<Int>, into out: inout [(Int?, Int?)]) {
        let n = ra.count, m = rb.count
        if n == 0 || m == 0 || n * m > 9_000_000 {
            out += ra.map { ($0, nil) }
            out += rb.map { (nil, $0) }
            return
        }
        var cost = [Int32](repeating: 0, count: (n + 1) * (m + 1))
        let w = m + 1
        for i in 0...n { cost[i * w] = Int32(i) }
        for j in 0...m { cost[j] = Int32(j) }
        for i in 1...n {
            for j in 1...m {
                let same = a[ra.lowerBound + i - 1] == b[rb.lowerBound + j - 1]
                cost[i * w + j] = min(cost[(i - 1) * w + j - 1] + (same ? 0 : 1), cost[(i - 1) * w + j] + 1, cost[i * w + j - 1] + 1)
            }
        }
        var i = n, j = m, tail: [(Int?, Int?)] = []
        while i > 0 || j > 0 {
            let here = cost[i * w + j]
            if i > 0, j > 0 {
                let same = a[ra.lowerBound + i - 1] == b[rb.lowerBound + j - 1]
                if here == cost[(i - 1) * w + j - 1] + (same ? 0 : 1) {
                    (i, j) = (i - 1, j - 1)
                    tail.append((ra.lowerBound + i, rb.lowerBound + j))
                    continue
                }
            }
            if i > 0, here == cost[(i - 1) * w + j] + 1 {
                i -= 1
                tail.append((ra.lowerBound + i, nil))
            } else {
                j -= 1
                tail.append((nil, rb.lowerBound + j))
            }
        }
        out += tail.reversed()
    }

    /// Word error rate of `text` against `reference`; nil without a reference.
    public static func wordErrorRate(_ text: Transcript, reference: Transcript) -> Double? {
        var errors = 0, total = 0
        for mine in [true, false] {
            let a = Comparison.tokens(reference, mine: mine).map(\.key), b = Comparison.tokens(text, mine: mine).map(\.key)
            errors += pairs(a, b).reduce(0) { n, p in
                if let i = p.0, let j = p.1, a[i] == b[j] { return n }
                return n + 1
            }
            total += a.count
        }
        return total == 0 ? nil : Double(errors) / Double(total)
    }
}

/// Several transcripts of one recording, laid out along the turns of the first.
public struct Comparison: Sendable {
    public struct Token: Hashable, Sendable {
        public var text: String
        public var t: Double
        public var differs: Bool
    }
    public struct Row: Identifiable, Hashable, Sendable {
        public var id: Int
        public var speaker: String
        public var t0: Double
        public var t1: Double
        /// One list per transcript, in the order given.
        public var cells: [[Token]]
        public var differs: Bool { cells.contains { $0.contains(where: \.differs) } }
    }

    public var rows: [Row]

    struct Source { var turn: Int, text: String, t: Double, key: String }

    /// The two sides of a call are compared apart: engines may order overlapping speech differently.
    static func tokens(_ transcript: Transcript, mine: Bool) -> [Source] {
        transcript.turns.enumerated().flatMap { n, turn -> [Source] in
            guard (turn.speaker == Speaker.me) == mine else { return [] }
            return zip(turn.words, turn.starts).compactMap { w, t in
                let key = Align.key(w)
                return key.isEmpty ? nil : Source(turn: n, text: String(w), t: t, key: key)
            }
        }
    }

    public init(_ transcripts: [Transcript]) {
        guard let base = transcripts.first else {
            rows = []
            return
        }
        rows = base.turns.enumerated().map { n, turn in
            Row(id: n, speaker: turn.speaker, t0: turn.t0, t1: turn.t1, cells: Array(repeating: [], count: transcripts.count))
        }
        for mine in [true, false] {
            let a = Self.tokens(base, mine: mine)
            var disputed = Set<Int>()
            for (column, other) in transcripts.enumerated().dropFirst() {
                let b = Self.tokens(other, mine: mine)
                var turn = a.first?.turn
                for (i, j) in Align.pairs(a.map(\.key), b.map(\.key)) {
                    if let i { turn = a[i].turn }
                    let same = i != nil && j != nil && a[i!].key == b[j!].key
                    if !same, let i { disputed.insert(i) }
                    // Speech the base missed entirely goes to the turn nearest in time.
                    if let j, let row = turn ?? Self.nearest(rows, b[j].t) {
                        rows[row].cells[column].append(Token(text: b[j].text, t: b[j].t, differs: !same))
                    }
                }
            }
            for (i, w) in a.enumerated() { rows[w.turn].cells[0].append(Token(text: w.text, t: w.t, differs: disputed.contains(i))) }
        }
    }

    private static func nearest(_ rows: [Row], _ t: Double) -> Int? {
        rows.indices.min { abs(rows[$0].t0 - t) < abs(rows[$1].t0 - t) }
    }
}
