import Foundation

/// Words Quorum found by itself that may be worth listening for. It only collects them; the list of keywords is the user's.
public struct Suggestions: Codable, Hashable, Sendable {
    /// What speaks for a word, weakest first.
    public enum Source: Int, Codable, Comparable, Sendable {
        /// The writer of the minutes found it, or two speech models disagreed about it and the user preferred this one.
        case seen
        /// Somebody in the meeting is called that.
        case person
        /// The user corrected it.
        case corrected

        public static func < (a: Source, b: Source) -> Bool { a.rawValue < b.rawValue }
    }

    public struct Word: Codable, Hashable, Identifiable, Sendable {
        public fileprivate(set) var keyword: Keyword
        /// The strongest source in each meeting.
        public fileprivate(set) var meetings: [String: Source]

        public var id: String { Suggestions.key(keyword.text) }
        public var source: Source { meetings.values.max() ?? .seen }
        /// Once by a machine may be a mistake.
        var isReady: Bool { source > .seen || meetings.count >= 2 }
    }

    private var words: [Word] = []
    /// Never to come back.
    private var dismissed: Set<String> = []
    /// More people than this in a call are an audience, and only those who speak are of interest.
    static let table = 8
    /// Words seen once wait here for the second time, though not for ever.
    static let most = 400

    public init() {}

    /// "Big query" and "BigQuery" are one word.
    static func key(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).map(Align.key).joined() }

    /// What is worth showing and not a keyword yet, the best reasons first; of one meeting or of all.
    public func ready(besides keywords: [Keyword], in meeting: String? = nil) -> [Word] {
        let known = Set(keywords.map { Self.key($0.text) })
        return words.filter { $0.isReady && !known.contains($0.id) && (meeting == nil || $0.meetings[meeting!] != nil) }
            .sorted { ($0.source, $0.meetings.count, $1.keyword.text) > ($1.source, $1.meetings.count, $0.keyword.text) }
    }

    private mutating func add(_ keyword: Keyword, _ source: Source, _ meeting: String) {
        let key = Self.key(keyword.text)
        guard key.count >= 2, !dismissed.contains(key) else { return }
        guard let i = words.firstIndex(where: { $0.id == key }) else {
            words.append(Word(keyword: keyword, meetings: [meeting: source]))
            if words.count > Self.most, let oldest = words.firstIndex(where: { !$0.isReady }) { words.remove(at: oldest) }
            return
        }
        // Whoever knows best also knows how it is written.
        if source > words[i].source { words[i].keyword.text = keyword.text }
        words[i].keyword.heard += keyword.heard.filter { !words[i].keyword.heard.contains($0) }
        words[i].meetings[meeting] = max(source, words[i].meetings[meeting] ?? source)
    }

    // MARK: Sources

    /// People of a call or of its event in the calendar.
    public mutating func meet(_ people: [String], spoke: Set<String> = [], in meeting: String) {
        for shown in (people.count <= Self.table ? spoke.union(people) : spoke).sorted() {
            if let name = Terms.person(shown) { add(Keyword(name), .person, meeting) }
        }
    }

    /// What the user put right by hand.
    @MainActor public mutating func correct(_ learned: [Keyword], in meeting: String, languages: [String]) {
        for word in learned {
            let isFromAnother = !word.heard.contains { $0.split(separator: " ").allSatisfy { !Terms.isSyllable(String($0)) && Terms.isKnown($0.lowercased(), languages) } }
            if let text = Terms.core(word.text, wasMisheard: isFromAnother, isName: true, languages) { add(Keyword(text, heard: text == word.text ? word.heard : []), .corrected, meeting) }
        }
    }

    /// What the writer of the minutes found in the transcript.
    @MainActor public mutating func read(_ terms: [Keyword], in transcript: Transcript, of meeting: String, languages: [String]) {
        for word in terms {
            let places = Terms.places(of: word.text, in: transcript).filter(\.isInside)
            // A speech model writes "Airflow" but "billing", so its capitals tell the product from the word.
            let isName = !places.isEmpty && places.allSatisfy { $0.text.first?.isUppercase == true }
            guard let text = Terms.core(word.text, wasMisheard: !word.heard.isEmpty, isName: isName, languages) else { continue }
            // One everyday word must not be written over wherever it is said.
            let heard = text != word.text ? [] : word.heard.filter { $0.contains(" ") || !Terms.isSyllable($0) && !Terms.isKnown($0.lowercased(), languages) }
            add(Keyword(text, heard: heard), .seen, meeting)
        }
    }

    /// Words on which `others` differ from the transcript the user preferred to them.
    public static func differences(_ chosen: Transcript, from others: [Transcript]) -> [Keyword] {
        func text(_ t: Transcript, _ mine: Bool) -> String { t.turns.filter { ($0.speaker == Speaker.me) == mine }.map(\.text).joined(separator: " ") }
        return others.flatMap { other in [true, false].flatMap { KeywordFixer.learn(from: text(other, $0), to: text(chosen, $0)) } }
            .filter { Terms.sounds($0.heard[0], like: $0.text) }
    }

    // MARK: Answers

    /// The user took it into the keywords, or wants it never again; also a keyword they deleted.
    public mutating func drop(_ text: String, forEver: Bool) {
        words.removeAll { $0.id == Self.key(text) }
        if forEver { dismissed.insert(Self.key(text)) }
    }

    /// Writing a keyword by hand takes back that it was dismissed.
    public mutating func want(_ text: String) { dismissed.remove(Self.key(text)) }

    /// A deleted meeting leaves nothing behind.
    public mutating func forget(_ meeting: String) {
        for i in words.indices { words[i].meetings[meeting] = nil }
        words.removeAll(where: \.meetings.isEmpty)
    }
}

extension Library {
    private var wordsFile: URL { root.appending(path: "words.json") }
    public func suggestions() -> Suggestions { readOrSetAside(Suggestions.self, "words.json") ?? Suggestions() }
    public func save(_ suggestions: Suggestions) throws { try Self.write(suggestions, wordsFile) }
}
