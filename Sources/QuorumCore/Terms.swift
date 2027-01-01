import NaturalLanguage
#if os(macOS)
    import AppKit
#else
    import UIKit
#endif

/// Tells names, products, acronyms and jargon from the words everybody uses. There is no word list: macOS has the English words (and those
/// of other languages people speak in the meetings), and what can be a Vietnamese syllable follows from how those are built.
public enum Terms {
    // MARK: Everyday words

    /// "nghiêng", "to" and "Khoa" can be Vietnamese, "dbt" and "cutover" cannot.
    static func isSyllable(_ word: String) -> Bool {
        let plain = String(String.UnicodeScalarView(word.lowercased().decomposedStringWithCanonicalMapping.unicodeScalars.filter { ![0x300, 0x301, 0x303, 0x309, 0x323].contains($0.value) }))
            .precomposedStringWithCanonicalMapping
        return plain.wholeMatch(of: #/(?:b|ch?|d|đ|gh?|gi|h|kh?|l|m|ngh?|nh|n|ph?|qu|r|s|th|tr|t|v|x)?(?:iêu|yêu|oai|oay|oeo|uây|uôi|uya|uyê|uyu|ươi|ươu|ai|ao|au|ay|âu|ây|eo|êu|ia|iê|iu|oa|oă|oe|oi|ôi|ơi|ua|uâ|uê|ui|uô|uơ|uy|ưa|ưi|ươ|ưu|yê|[aăâeêioôơuưy])(?:ch|c|m|ng|nh|n|p|t)?/#) != nil
    }

    /// Whether macOS knows the word as somebody would write it in the middle of a sentence. "airflow" and "billing" are words, "dbt" is none.
    @MainActor static func isKnown(_ word: String, _ languages: [String], besidesEnglish: Bool = true) -> Bool {
        let languages = Set(languages + (besidesEnglish ? ["en"] : [])).subtracting(["vi"])
        #if os(macOS)
            let checker = NSSpellChecker.shared
            return languages.filter(checker.availableLanguages.contains).contains { language in
                checker.checkSpelling(of: word, startingAt: 0, language: language, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
            }
        #else
            let checker = UITextChecker(), all = NSRange(location: 0, length: word.utf16.count)
            return languages.compactMap { language in UITextChecker.availableLanguages.first { $0.hasPrefix(language) } }.contains { language in
                checker.rangeOfMisspelledWord(in: word, range: all, startingAt: 0, wrap: false, language: language).location == NSNotFound
            }
        #endif
    }

    /// Whether a word is one of the languages of the meetings, for `KeywordFixer`, which works off the main actor. The spell checker does
    /// not, so this goes there and waits; it is asked only about a word that would otherwise be written over.
    public static func dictionary(_ languages: [String]) -> @Sendable (String) -> Bool {
        { word in
            // With a capital it may be a name that another language has, such as "Maroc".
            let asked = word.first?.isUppercase == true ? languages + ["de", "es", "fr", "it", "pt"] : languages
            @Sendable func ask() -> Bool { MainActor.assumeIsolated { isKnown(word, asked) || isKnown(word.lowercased(), asked) } }
            return Thread.isMainThread ? ask() : DispatchQueue.main.sync(execute: ask)
        }
    }

    /// What macOS knows about an English word in a sentence: its basic form, and whether it is a place.
    private static func tag(_ word: String, _ scheme: NLTagScheme) -> NLTag? {
        let tagger = NLTagger(tagSchemes: [scheme]), text = "We talked about \(word) today."
        tagger.string = text
        tagger.setLanguage(.english, range: text.startIndex..<text.endIndex)
        return tagger.tag(at: text.range(of: word)!.lowerBound, unit: .word, scheme: scheme).0
    }

    /// Everybody knows and no speech model misses: PowerPoint and VAT have a basic form in the dictionary, BigQuery and KPI have none.
    private static func isFamous(_ word: String) -> Bool { tag(word, .lemma)?.rawValue.isEmpty == false }

    /// "Tuesday", "January" and "Vietnam" are written with a capital and are still nothing special.
    @MainActor private static func isGeneralName(_ word: String, _ languages: [String]) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en")
        return (calendar.weekdaySymbols + calendar.monthSymbols).contains(word) || tag(word, .nameType) == .placeName && isKnown(word, languages)
    }

    private enum Kind { case special, english, vietnamese }

    @MainActor private static func kind(_ word: String, _ languages: [String]) -> Kind {
        let letters = word.filter(\.isLetter)
        guard letters.count >= 2 else { return .english }
        // BigQuery, iPhone, K8s
        // The checker passes everything with a digit in it.
        if word.contains(where: \.isNumber) { return isFamous(word) ? .english : .special }
        if letters.dropFirst().contains(where: \.isUppercase) { return isFamous(word) || isKnown(word.lowercased(), languages) ? .english : .special }
        if isSyllable(word) { return .vietnamese }
        // German writes its everyday nouns with a capital.
        let isEveryday = isKnown(word.lowercased(), languages) || languages.contains("de") && isKnown(word, ["de"], besidesEnglish: false)
        return isEveryday || isGeneralName(word, languages) ? .english : .special
    }

    /// The part of `found` that is worth a keyword, or nil. `wasMisheard` when a speech model wrote something else there: then an everyday
    /// English word counts too, because "cutover" in a Vietnamese sentence comes out as "cu to ve".
    @MainActor static func core(_ text: String, wasMisheard: Bool, isName: Bool, _ languages: [String]) -> String? {
        var words = text.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: .punctuationCharacters) }.filter { !$0.isEmpty }
        // In "bảng BigQuery" and "dbt model" only one word is the term.
        func isFiller(_ word: String) -> Bool { word == word.lowercased() && kind(word, languages) != .special }
        if words.contains(where: { kind($0, languages) == .special }) {
            while let first = words.first, isFiller(first) { words.removeFirst() }
            while let last = words.last, isFiller(last) { words.removeLast() }
        }
        guard (1...4).contains(words.count), words.joined().count <= 40 else { return nil }
        // Without a dictionary or spaces between words there is no telling.
        guard words.allSatisfy({ $0.unicodeScalars.allSatisfy { !$0.properties.isAlphabetic || $0.value < 0x250 || (0x1E00...0x1EFF).contains($0.value) } }) else { return nil }
        let kinds = words.map { kind($0, languages) }, areCapital = words.allSatisfy { $0.first?.isUppercase == true }
        let isTerm = kinds.contains(.special)
            // Speech models write Vietnamese names as they are spelled; only a full name is worth something.
            // The capitals of API and PowerPoint tell nothing.
            || (kinds.allSatisfy { $0 == .vietnamese } ? areCapital && words.count >= 3 : wasMisheard || areCapital && isName && words.contains { $0.dropFirst() == $0.dropFirst().lowercased() })
        return isTerm ? words.joined(separator: " ") : nil
    }

    // MARK: What the writer of the minutes found

    /// Of what a model claims to have found only what is really in the transcript, with the form it has there when that sounds like it.
    static func check(_ claimed: [(term: String, heard: String?)], in transcript: Transcript) -> [Keyword] {
        var out: [Keyword] = []
        for (term, heard) in claimed {
            let form = heard.flatMap { places(of: $0, in: transcript).first?.text }, isThere = !places(of: term, in: transcript).isEmpty
            var word = Keyword(term)
            if let form, Align.key(form.filter { !$0.isWhitespace }) != Align.key(term.filter { !$0.isWhitespace }), sounds(form, like: term) { word.heard = [form] }
            if isThere || !word.heard.isEmpty { out.remember(word) }
        }
        return out
    }

    /// Where `text` is said, however the speech model divided it into words, and whether it stands inside a sentence.
    static func places(of text: String, in transcript: Transcript) -> [(text: String, isInside: Bool)] {
        let want = text.split(whereSeparator: \.isWhitespace).map(Align.key).joined()
        guard !want.isEmpty else { return [] }
        var out: [(String, Bool)] = []
        for turn in transcript.turns {
            let words = turn.words, keys = words.map(Align.key)
            for i in keys.indices where !keys[i].isEmpty && want.hasPrefix(keys[i]) {
                var joined = "", end = i
                while end < keys.count, joined.count < want.count { (joined, end) = (joined + keys[end], end + 1) }
                guard joined == want else { continue }
                out.append((words[i..<end].joined(separator: " ").trimmingCharacters(in: .punctuationCharacters), i > 0 && !".?!:…".contains(words[i - 1].last!)))
            }
        }
        return out
    }

    /// Whether one may be a mishearing of the other: "sờ nâu phờ lếch" of "Snowflake", though not "doanh thu" of "revenue", which a model
    /// likes to translate.
    static func sounds(_ a: String, like b: String) -> Bool {
        let a = Sound(a), b = Sound(b)
        return Sound.likeness(a.letters, b.letters) + Sound.likeness(a.bones, b.bones) >= 1
    }

    /// How a word sounds, roughly: its plain letters, and its consonants in the groups that are mixed up between Vietnamese and English.
    struct Sound: Sendable {
        let letters: [UInt8], bones: [UInt8]

        init(_ text: String) { self.init(letters: Self.letters(text)) }

        /// Without case, accents and whatever is no letter.
        static func letters(_ text: String) -> [UInt8] {
            text.lowercased().replacing("đ", with: "d").folding(options: .diacriticInsensitive, locale: nil).utf8
                .filter { $0 >= UInt8(ascii: "a") && $0 <= UInt8(ascii: "z") }
        }

        init(letters: [UInt8]) {
            self.letters = letters
            var bones: [UInt8] = [], i = 0
            while i < letters.count {
                var one = i + 1 < letters.count ? Self.pairs[UInt16(letters[i]) << 8 | UInt16(letters[i + 1])] : nil
                i += one == nil ? 1 : 2
                one = one ?? Self.singles[Int(letters[i - 1] - UInt8(ascii: "a"))]
                if let one, one != 0, bones.last != one { bones.append(one) }
            }
            self.bones = bones
        }

        private static let pairs: [UInt16: UInt8] = Dictionary(uniqueKeysWithValues:
            [("kh", "k"), ("ph", "p"), ("th", "t"), ("ch", "k"), ("tr", "s"), ("ng", "n"), ("nh", "n"), ("gi", "s")]
                .map { pair, one in (pair.utf8.reduce(0) { $0 << 8 | UInt16($1) }, one.utf8.first!) })
        /// By letter; 0 for the vowels and what is hardly heard.
        private static let singles: [UInt8] = {
            var table = [UInt8](repeating: 0, count: 26)
            for (group, one) in [("cqgk", "k"), ("xzjs", "s"), ("dt", "t"), ("bpvf", "p"), ("lr", "l"), ("mn", "n")] {
                for letter in group.utf8 { table[Int(letter - UInt8(ascii: "a"))] = one.utf8.first! }
            }
            return table
        }()

        /// 1 for the same, 0 for nothing in common or nothing at all.
        static func likeness(_ a: [UInt8], _ b: [UInt8]) -> Double {
            let longer = max(a.count, b.count)
            return longer == 0 ? 0 : 1 - Double(distance(a, b)) / Double(longer)
        }

        /// Edits from one to the other.
        static func distance(_ a: [UInt8], _ b: [UInt8]) -> Int {
            var row = Array(0...b.count)
            for (i, x) in a.enumerated() {
                var before = row[0]
                row[0] = i + 1
                for (j, y) in b.enumerated() {
                    let cost = min(row[j + 1] + 1, row[j] + 1, before + (x == y ? 0 : 1))
                    before = row[j + 1]
                    row[j + 1] = cost
                }
            }
            return row[b.count]
        }
    }

    // MARK: Names

    /// A participant as they would be written, or nil for "iPhone của Lan", "Room 3" and an address.
    static func person(_ shown: String) -> String? {
        let name = shown.replacing(#/\s*[(\[|].*$/#, with: "").trimmingCharacters(in: .whitespaces), words = name.split(separator: " ")
        // "van" and "de" may be small, "họp" in the name of a room may not.
        func fits(_ word: Substring) -> Bool { word.first!.isUppercase || !word.first!.isCased || word.count <= 3 && word.allSatisfy(\.isASCII) }
        guard (1...5).contains(words.count), name.count >= 2, words.allSatisfy(fits), !words[0].first!.isLowercase, !words.last!.first!.isLowercase,
              name.allSatisfy({ $0.isLetter || " .'’-".contains($0) }) else { return nil }
        return name
    }
}
