import Foundation

/// Words to look for. A word typed without tone marks ("hop") finds it with any of them ("họp", "hợp"); one typed with marks
/// finds exactly that word.
public struct Query: Sendable {
    private let words: [(key: String, marked: Bool)]

    /// The words of a text, ready to be asked many times: a search runs at every letter typed.
    public struct Index: Sendable {
        let keys: Set<String>, plain: Set<String>

        public init(_ words: some Sequence<Substring>) {
            keys = Set(words.map { Align.key($0) })
            plain = Set(keys.map(Query.plain))
        }
    }

    public init(_ text: String) {
        words = text.split(whereSeparator: \.isWhitespace).compactMap { word in
            let key = Align.key(word)
            return key.isEmpty ? nil : (key, key != Self.plain(key))
        }
    }

    public var isEmpty: Bool { words.isEmpty }

    /// Every word is somewhere in the text. Plain words match from their start; an empty query matches everything.
    public func matches(_ text: String) -> Bool { words.isEmpty || matches(Index(text.split(whereSeparator: \.isWhitespace))) }

    public func matches(_ index: Index) -> Bool {
        words.allSatisfy { w in w.marked ? index.keys.contains(w.key) : index.plain.contains { $0.hasPrefix(w.key) } }
    }

    private static func plain(_ key: String) -> String {
        var out = String.UnicodeScalarView()
        for u in key.decomposedStringWithCanonicalMapping.unicodeScalars where u.properties.generalCategory != .nonspacingMark {
            out.append(u == "đ" ? "d" : u)
        }
        return String(out)
    }
}
