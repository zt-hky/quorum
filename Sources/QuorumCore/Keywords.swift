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
    /// A keyword found by how it sounds: what stood there and what was written instead.
    public struct Sounded: Codable, Hashable, Sendable {
        public var heard: String
        public var keyword: String
        public init(_ heard: String, as keyword: String) {
            self.heard = heard
            self.keyword = keyword
        }
        /// The same for every spelling of the two.
        var id: String { Suggestions.key(heard) + "\t" + Suggestions.key(keyword) }
    }

    private struct Form: Sendable { var text: String, words: Int }
    private struct Target: Sendable { var text: String, sound: Terms.Sound }
    /// By the keys of the words, joined: engines cut unknown terms anywhere, so "cuto ve" is found by "cu to ve".
    private var forms: [String: Form] = [:]
    private var longest = 0
    /// By the first consonant: only words that begin alike are compared.
    private var targets: [UInt8: [Target]] = [:]
    private let refused: Set<String>
    private let isWord: (@Sendable (String) -> Bool)?
    /// Shorter terms glued from several words are too close to common speech.
    private static let splittable = 5
    /// How alike a span and a keyword sound at least, see `Terms.Sound`. Measured on 120 clips of medical and everyday Vietnamese with all
    /// their terms as keywords.
    private static let alike = 0.74
    /// Shorter keywords are too close to too much.
    private static let soundable = 4

    /// With `isWord`, which tells the words of the meetings' languages, a keyword is also found by how it sounds, except where `refused`
    /// says that this once was wrong. Without it only the known spellings count.
    public init(_ keywords: [Keyword], refused: Set<String> = [], isWord: (@Sendable (String) -> Bool)? = nil) {
        self.refused = refused
        self.isWord = isWord
        for k in keywords {
            let text = k.text.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            for (spelling, isHeard) in [(text, false)] + k.heard.map({ ($0, true) }) {
                let words = spelling.split(whereSeparator: \.isWhitespace).map(Align.key).filter { !$0.isEmpty }, key = words.joined()
                // What was heard wins over a keyword that happens to look the same.
                guard !words.isEmpty, isHeard || forms[key] == nil else { continue }
                forms[key] = Form(text: text, words: words.count)
                longest = max(longest, words.count + 2)
            }
            let sound = Terms.Sound(text)
            // With one consonant sound, any word that has it would do.
            if isWord != nil, sound.letters.count >= Self.soundable, sound.bones.count >= 2 { targets[sound.bones[0], default: []].append(Target(text: text, sound: sound)) }
        }
    }

    /// Longest match first; the new words share the time of the old ones.
    public func fix(_ words: [SpokenWord]) -> [SpokenWord] {
        var found: [Sounded] = []
        return fix(words, found: &found)
    }

    /// The same, and `found` gets what was recognised by its sound.
    public func fix(_ words: [SpokenWord], found: inout [Sounded]) -> [SpokenWord] {
        guard !forms.isEmpty else { return words }
        let keys = words.map { Align.key($0.text) }
        var out: [SpokenWord] = [], i = 0, looked: [String: Looked] = [:]
        while i < words.count {
            var hit = match(keys, at: i)
            if let (count, text) = hit, count == 1, Self.isCommonWord(words[i].text, text) { hit = nil }
            if hit == nil, !targets.isEmpty, let (count, text) = sounding(words, keys, at: i, &looked) {
                hit = (count, text)
                found.append(Sounded(Self.spelled(words[i..<i + count]), as: text))
            }
            guard let (count, text) = hit else {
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

    /// "kỳ này" is not about somebody called Kỳ, nor "thanh toán" about Thanh.
    private static func isCommonWord(_ word: String, _ name: String) -> Bool {
        word.first?.isLowercase == true && name.first?.isUppercase == true && name.dropFirst().allSatisfy(\.isLowercase) && Align.key(word) == Align.key(name)
            && Terms.isSyllable(word.trimmingCharacters(in: .punctuationCharacters))
    }

    private func match(_ keys: [String], at i: Int) -> (Int, String)? {
        for n in stride(from: min(longest, keys.count - i), through: 1, by: -1) {
            let part = keys[i..<i + n], key = part.joined()
            guard !part.contains(""), let form = forms[key], n == form.words || key.count >= Self.splittable else { continue }
            return (n, form.text)
        }
        return nil
    }

    // MARK: By sound

    /// What was worked out about a word; the same ones come again and again.
    private struct Looked { var text: String, isSyllable: Bool, letters: [UInt8], pauses: Bool }
    private typealias Guess = (likeness: Double, text: String)

    /// Up to three words that sound like a keyword. A longer span counts only when it sounds more like it than any of its parts.
    private func sounding(_ words: [SpokenWord], _ keys: [String], at i: Int, _ looked: inout [String: Looked]) -> (Int, String)? {
        var best: (count: Int, guess: Guess)?
        for n in 1...min(3, words.count - i) {
            guard let guess = resemblance(words, keys, i..<i + n, &looked), guess.likeness > best?.guess.likeness ?? 0 else { continue }
            let isBeaten = (1..<max(n, 1)).contains { m in
                (i...i + n - m).contains { resemblance(words, keys, $0..<$0 + m, &looked).map { $0.likeness >= guess.likeness } == true }
            }
            if !isBeaten { best = (n, guess) }
        }
        return best.map { ($0.count, $0.guess.text) }
    }

    /// The keyword a span sounds like, unless it cannot be one: with a comma inside, of Vietnamese syllables only, or holding a word
    /// that is known or a keyword already.
    private func resemblance(_ words: [SpokenWord], _ keys: [String], _ span: Range<Int>, _ looked: inout [String: Looked]) -> Guess? {
        var letters: [UInt8] = [], isForeign = false
        for i in span {
            let word = words[i].text
            let seen = looked[word] ?? {
                let text = word.trimmingCharacters(in: .punctuationCharacters)
                return Looked(text: text, isSyllable: Terms.isSyllable(text), letters: Terms.Sound.letters(text), pauses: !Self.tail(word).isEmpty)
            }()
            looked[word] = seen
            guard !seen.letters.isEmpty, i == span.upperBound - 1 || !seen.pauses else { return nil }
            letters += seen.letters
            isForeign = isForeign || !seen.isSyllable
        }
        guard isForeign else { return nil }
        let sound = Terms.Sound(letters: letters)
        guard let first = sound.bones.first, let near = targets[first] else { return nil }
        var best: Guess?, heard: String?
        for target in near {
            // Both halves of the likeness must do their part, which the lengths alone often rule out.
            let needed = 2 * max(Self.alike, best?.likeness ?? 0) - 1, longer = max(letters.count, target.sound.letters.count)
            guard Double(abs(letters.count - target.sound.letters.count)) <= (1 - needed) * Double(longer) else { continue }
            let bones = Terms.Sound.likeness(sound.bones, target.sound.bones)
            guard bones >= needed else { continue }
            let likeness = (bones + Terms.Sound.likeness(letters, target.sound.letters)) / 2
            guard likeness >= Self.alike, likeness > best?.likeness ?? 0 else { continue }
            heard = heard ?? Self.spelled(words[span])
            if !refused.contains(Sounded(heard!, as: target.text).id) { best = (likeness, target.text) }
        }
        guard best != nil, let isWord else { return nil }
        for from in span where (from..<span.upperBound).contains(where: { forms[keys[from...$0].joined()] != nil }) { return nil }
        // Asked last: it is the dearest question, and few spans come this far.
        guard !span.contains(where: { looked[words[$0].text]!.isSyllable == false && isWord(looked[words[$0].text]!.text) }) else { return nil }
        return best
    }

    private static func spelled(_ words: ArraySlice<SpokenWord>) -> String {
        words.map(\.text).joined(separator: " ").trimmingCharacters(in: .punctuationCharacters)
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
            // A name written over is kept too: it may have been written there by a keyword that was wrong.
            guard run.from.count > 1 || heard.count >= 5 || text.contains(where: \.isUppercase) || heard.count == 4 && heard.first!.isUppercase else { return nil }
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
    /// Takes away what was heard where the user has said that it is not the keyword.
    public mutating func forget(_ refused: Set<String>) {
        for i in indices {
            let text = self[i].text
            self[i].heard.removeAll { refused.contains(KeywordFixer.Sounded($0, as: text).id) }
        }
    }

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
