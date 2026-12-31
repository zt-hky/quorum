import Foundation

/// Finds a text inside a line, letter by letter, the way ⌘F does. A word typed without tone marks ("hop") finds it with any of
/// them ("họp", "hợp"); one typed with marks finds exactly that word, like `Query` does for whole meetings.
public struct Finder: Sendable {
    private let needle: [Character]
    /// Per word of the query: its key when it was typed with marks, nil when any marks will do.
    private let marked: [String?]

    public init(_ query: String) {
        let words = query.split(whereSeparator: \.isWhitespace)
        needle = Array(words.map { String(Self.plain($0)) }.joined(separator: " "))
        marked = words.map { word in
            let key = Align.key(word)
            return key == Align.key(String(Self.plain(word))) ? nil : key
        }
    }

    public var isEmpty: Bool { needle.isEmpty }

    /// Where it stands in `text`, as offsets of characters. Places do not overlap.
    public func ranges(in text: String) -> [Range<Int>] {
        guard !needle.isEmpty else { return [] }
        // The folded text, and for each of its characters the one of `text` it came from.
        var hay: [Character] = [], origin: [Int] = []
        hay.reserveCapacity(text.utf8.count)
        origin.reserveCapacity(text.utf8.count)
        let characters = Array(text)
        for (i, c) in characters.enumerated() {
            if c.isWhitespace {
                if hay.last != " " { hay.append(" "); origin.append(i) }
            } else {
                for folded in Self.plain(c) { hay.append(folded); origin.append(i) }
            }
        }
        var found: [Range<Int>] = [], i = 0
        while i + needle.count <= hay.count {
            guard hay[i] == needle[0], hay[i..<i + needle.count].elementsEqual(needle) else { i += 1; continue }
            let range = origin[i]..<origin[i + needle.count - 1] + 1
            if keepsMarks(characters[range]) {
                found.append(range)
                i += needle.count
            } else {
                i += 1
            }
        }
        return found
    }

    private func keepsMarks(_ match: ArraySlice<Character>) -> Bool {
        guard marked.contains(where: { $0 != nil }) else { return true }
        let pieces = match.split(whereSeparator: \.isWhitespace)
        guard pieces.count == marked.count else { return false }
        return zip(pieces, marked).allSatisfy { piece, key in key == nil || Align.key(String(piece)) == key }
    }

    /// Lower case and no marks: "Đường" → "duong".
    static func plain(_ text: some StringProtocol) -> [Character] { text.flatMap(plain) }

    private static func plain(_ c: Character) -> [Character] {
        if c.isASCII { return [Character(c.lowercased())] }
        var out = String.UnicodeScalarView()
        for u in String(c).lowercased().decomposedStringWithCanonicalMapping.unicodeScalars where u.properties.generalCategory != .nonspacingMark {
            out.append(u == "đ" ? "d" : u)
        }
        return Array(String(out))
    }

    /// The part of `text` around a place, short enough for one line of a list.
    public static func snippet(of text: String, around match: Range<Int>, length: Int = 80) -> (text: String, match: Range<Int>) {
        let characters = Array(text)
        guard characters.count > length else { return (text, match) }
        var from = max(match.lowerBound - length / 4, 0)
        // Begin at a word.
        while from > 0, from < match.lowerBound, !characters[from - 1].isWhitespace { from += 1 }
        let to = min(from + length, characters.count)
        let lead = from > 0 ? "…" : "", shift = lead.count - from
        return (lead + String(characters[from..<to]) + (to < characters.count ? "…" : ""),
                match.lowerBound + shift..<min(match.upperBound, to) + shift)
    }
}

/// A place in a transcript where the text of ⌘F stands.
public struct Found: Hashable, Sendable {
    /// ID of the turn.
    public var turn: Int
    public var range: Range<Int>
}

extension Transcript {
    public func find(_ finder: Finder) -> [Found] {
        guard !finder.isEmpty else { return [] }
        return turns.flatMap { turn in finder.ranges(in: turn.text).map { Found(turn: turn.id, range: $0) } }
    }

    /// The line to show for a search of the library: where the words stand together, else where the first of them is said.
    public func line(for search: String) -> (turn: Turn, text: String, match: Range<Int>)? {
        let whole = Finder(search), first = Finder(search.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? "")
        for finder in [whole, first] where !finder.isEmpty {
            for turn in turns {
                guard let range = finder.ranges(in: turn.text).first else { continue }
                let cut = Finder.snippet(of: turn.text, around: range)
                return (turn, cut.text, cut.match)
            }
        }
        return nil
    }
}
