import Foundation

/// A name or term as the user writes it, and what engines have made of it.
public struct Keyword: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID()
    public var text: String
    /// "cu to ve" for "cutover".
    public var heard: [String]
    public init(_ text: String, heard: [String] = []) {
        self.text = text
        self.heard = heard
    }
}

/// Puts keywords right in what an engine heard. It works on every engine, also on the ones that take no hints.
public struct KeywordFixer: Sendable {
    private struct Form: Sendable { var text: String, words: Int, isHeard: Bool }
    /// By the keys of the words, joined: engines cut unknown terms anywhere, so "cuto ve" is found by "cu to ve".
    private var forms: [String: Form] = [:]
    private var longest = 0
    /// Shorter terms glued from several words are too close to common speech.
    private static let splittable = 5

    public init(_ keywords: [Keyword]) {
        for k in keywords {
            let text = k.text.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            for (spelling, isHeard) in [(text, false)] + k.heard.map({ ($0, true) }) {
                let words = spelling.split(whereSeparator: \.isWhitespace).map(Align.key).filter { !$0.isEmpty }, key = words.joined()
                // What was heard wins over a keyword that happens to look the same.
                guard !words.isEmpty, isHeard || forms[key] == nil else { continue }
                forms[key] = Form(text: text, words: words.count, isHeard: isHeard)
                longest = max(longest, words.count + 2)
            }
        }
    }

    /// Longest match first; the new words share the time of the old ones.
    public func fix(_ words: [SpokenWord]) -> [SpokenWord] {
        guard !forms.isEmpty else { return words }
        let keys = words.map { Align.key($0.text) }
        var out: [SpokenWord] = [], i = 0
        while i < words.count {
            guard let (count, text) = match(keys, at: i), !(count == 1 && Self.isCommonWord(words[i].text, text)) else {
                out.append(words[i])
                i += 1
                continue
            }
            let last = words[i + count - 1]
            out += Turns.words(of: text + Self.tail(last.text), t0: words[i].t0, t1: last.t1)
            i += count
        }
        return out
    }

    /// "kỳ này" is not about somebody called Kỳ.
    private static func isCommonWord(_ word: String, _ name: String) -> Bool {
        word.first?.isLowercase == true && name.count <= 4 && Align.key(word) == Align.key(name) && name.dropFirst().allSatisfy(\.isLowercase)
            && name.first?.isUppercase == true
    }

    private func match(_ keys: [String], at i: Int) -> (Int, String)? {
        for n in stride(from: min(longest, keys.count - i), through: 1, by: -1) {
            let part = keys[i..<i + n], key = part.joined()
            guard !part.contains(""), let form = forms[key], n == form.words || key.count >= Self.splittable else { continue }
            return (n, form.text)
        }
        return nil
    }

    /// The comma or full stop after a word.
    private static func tail(_ word: String) -> String {
        String(word.reversed().prefix { ",.?!:;…".contains($0) }.reversed())
    }

    /// What the user corrected: each place where a few words changed, short enough to be one term.
    public static func learn(from old: String, to new: String) -> [Keyword] {
        let a = old.split(whereSeparator: \.isWhitespace).map(String.init), b = new.split(whereSeparator: \.isWhitespace).map(String.init)
        let ka = a.map(Align.key), kb = b.map(Align.key)
        var runs: [(from: [Int], to: [Int])] = [], open = false
        for (i, j) in Align.pairs(ka, kb) {
            if let i, let j, ka[i] == kb[j] { open = false; continue }
            if !open { runs.append(([], [])) }
            open = true
            if let i { runs[runs.count - 1].from.append(i) }
            if let j { runs[runs.count - 1].to.append(j) }
        }
        let marks = CharacterSet.punctuationCharacters
        return runs.compactMap { run in
            guard (1...5).contains(run.from.count), (1...4).contains(run.to.count) else { return nil }
            let heard = run.from.map { a[$0] }.joined(separator: " ").trimmingCharacters(in: marks)
            let text = run.to.map { b[$0] }.joined(separator: " ").trimmingCharacters(in: marks)
            // One or two letters would later change words that were right.
            guard Align.key(heard).count >= 3, Align.key(text).count >= 2 else { return nil }
            // Neither would one common word for another, unless it is a name or a long one.
            guard run.from.count > 1 || heard.count >= 5 || text.contains(where: \.isUppercase) else { return nil }
            return Keyword(text, heard: [heard])
        }
    }
}

extension Transcript {
    /// The same speech with the keywords put right.
    public func applying(_ fixer: KeywordFixer) -> Transcript {
        var copy = self
        for (i, turn) in turns.enumerated() {
            let ends = turn.starts.dropFirst() + [turn.t1]
            let words = zip(turn.words, zip(turn.starts, ends)).map { SpokenWord(String($0), $1.0, $1.1) }
            let fixed = fixer.fix(words)
            guard fixed != words else { continue }
            copy.turns[i].text = fixed.map(\.text).joined(separator: " ")
            copy.turns[i].starts = fixed.map(\.t0)
        }
        return copy
    }
}

extension [Keyword] {
    /// Adds what was heard to the keyword when it is there already.
    public mutating func remember(_ new: Keyword) {
        if let i = firstIndex(where: { $0.text == new.text }) {
            self[i].heard += new.heard.filter { !self[i].heard.contains($0) }
        } else {
            append(new)
        }
    }

    /// Mentions of each keyword, most frequent first, with the times they are said.
    public func mentions(in transcript: Transcript) -> [(text: String, times: [Double])] {
        var found: [String: [Double]] = [:]
        let wanted = compactMap { k -> (String, [String])? in
            let keys = k.text.split(whereSeparator: \.isWhitespace).map(Align.key).filter { !$0.isEmpty }
            return keys.isEmpty ? nil : (k.text, keys)
        }
        for turn in transcript.turns {
            let keys = turn.words.map(Align.key)
            for (text, want) in wanted where keys.count >= want.count {
                for i in 0...(keys.count - want.count) where keys[i..<i + want.count].elementsEqual(want) { found[text, default: []].append(turn.starts[i]) }
            }
        }
        return found.map { ($0.key, $0.value) }.sorted { ($1.1.count, $0.0) < ($0.1.count, $1.0) }
    }
}
