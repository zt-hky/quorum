import Foundation

// What typing in the editor of the minutes stands for: Markdown around words and at the start of a line, and web addresses.

public enum Typing {
    /// A pair of marks around words, or a link written as Markdown, that was just closed.
    public struct Mark: Equatable, Sendable {
        /// All of it, and the words that stay, as UTF-16 offsets into the line it was found in.
        public var range: Range<Int>, inner: Range<Int>
        public var style: RichText.Style
        public var link: String?

        public init(range: Range<Int>, inner: Range<Int>, style: RichText.Style = [], link: String? = nil) {
            self.range = range
            self.inner = inner
            self.style = style
            self.link = link
        }
    }

    /// The mark `words`, the line up to the caret, ends in.
    public static func mark(endingIn words: String) -> Mark? {
        func offset(_ index: String.Index) -> Int { index.utf16Offset(in: words) }
        /// The character before a match, and whether the match may follow it.
        func allowed(_ start: String.Index, _ refuse: (Character) -> Bool) -> Bool { words[..<start].last.map { !refuse($0) } ?? true }
        func word(_ c: Character) -> Bool { c.isLetter || c.isNumber }
        func found(_ whole: Range<String.Index>, _ inner: Substring, _ style: RichText.Style = [], link: String? = nil) -> Mark {
            Mark(range: offset(whole.lowerBound)..<offset(whole.upperBound), inner: offset(inner.startIndex)..<offset(inner.endIndex), style: style, link: link)
        }

        if let m = words.firstMatch(of: #/`([^`\n\u{2028}]+)`$/#) {
            return m.1.allSatisfy(\.isWhitespace) ? nil : found(m.range, m.1, .code)
        }
        // Inside code that is still open, marks are only signs.
        if words.count(where: { $0 == "`" }) % 2 == 1 { return nil }
        if let m = words.firstMatch(of: #/\*\*(?![\s*])([^*\n\u{2028}]*[^\s*])\*\*$/#), allowed(m.range.lowerBound, { $0 == "*" }) { return found(m.range, m.1, .bold) }
        if let m = words.firstMatch(of: #/~~(?![\s~])([^~\n\u{2028}]*[^\s~])~~$/#), allowed(m.range.lowerBound, { $0 == "~" }) {
            return found(m.range, m.1, .strikethrough)
        }
        if let m = words.firstMatch(of: #/==(?![\s=])([^=\n\u{2028}]*[^\s=])==$/#), allowed(m.range.lowerBound, { $0 == "=" }) { return found(m.range, m.1, .highlight) }
        // One sign beside a letter or a number is part of it, as in file names and sums.
        if let m = words.firstMatch(of: #/\*(?![\s*])([^*\n\u{2028}]*[^\s*])\*$/#), allowed(m.range.lowerBound, { $0 == "*" || word($0) }) {
            return found(m.range, m.1, .italic)
        }
        if let m = words.firstMatch(of: #/_(?![\s_])([^_\n\u{2028}]*[^\s_])_$/#), allowed(m.range.lowerBound, { $0 == "_" || word($0) }) {
            return found(m.range, m.1, .italic)
        }
        if let m = words.firstMatch(of: #/\[([^\[\]\n\u{2028}]+)\]\(([^()\s]+)\)$/#), allowed(m.range.lowerBound, { $0 == "!" }) {
            return found(m.range, m.1, link: normalized(String(m.2)))
        }
        return nil
    }

    /// What the line becomes when `prefix`, all that stands before the caret, was typed at the start of it; nil when it stays.
    public static func block(for prefix: String, in block: Minutes.Block) -> Minutes.Block? {
        let plain = block.kind == .paragraph, indent = block.indent
        var new: Minutes.Block? = switch prefix {
        case "- ", "* ", "+ ", "• ": plain ? .init(.bullet, indent: indent) : nil
        case "1. ", "1) ": plain ? .init(.numbered, indent: indent) : nil
        case "[] ", "[ ] ": plain || block.kind == .bullet ? .init(.task, indent: indent) : nil
        case "[x] ": plain ? .init(.task, indent: indent, done: true) : nil
        case "# ": plain ? .init(.title) : nil
        case "## ": plain ? .init(.heading) : nil
        case "### ": plain ? .init(.subheading) : nil
        // Also the quotes the system writes for the typed one.
        case "> ", "\" ", "“ ", "” ": plain ? .init(.quote) : nil
        case "---": plain ? .init(.divider) : nil
        default: nil
        }
        new?.t = block.t
        return new
    }

    /// Where the web address `word` leads, when it is one.
    public static func address(_ word: some StringProtocol) -> String? {
        let word = String(word)
        if word.wholeMatch(of: #/(?i)https?://[^\s<>"/.][^\s<>"]*|(?i)mailto:[^\s<>"@]+@[^\s<>"@]+/#) != nil { return word }
        if word.wholeMatch(of: #/(?i)www\.[^\s<>"/.]+\.[^\s<>"]{2,}/#) != nil { return "https://" + word }
        return nil
    }

    /// What a link field's words stand for: without a scheme it is a web page.
    public static func normalized(_ address: String) -> String {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        return address.isEmpty || address.contains(":") ? address : "https://" + address
    }

    /// A word without the brackets, quotes and punctuation a sentence puts around it.
    static func bare(_ word: Substring) -> Substring {
        var word = word.drop { "([{<\"'“‘".contains($0) }
        while let last = word.last, ".,;:!?\"'”’>]}".contains(last) || last == ")" && word.count(where: { $0 == "(" }) < word.count(where: { $0 == ")" }) {
            word = word.dropLast()
        }
        return word
    }

    /// The address the line ends in, with its place as UTF-16 offsets.
    public static func addressEnding(_ words: String) -> (range: Range<Int>, link: String)? {
        guard let last = words.last, !last.isWhitespace else { return nil }
        let start = words.lastIndex(where: \.isWhitespace).map { words.index(after: $0) } ?? words.startIndex
        let word = bare(words[start...])
        guard let link = address(word) else { return nil }
        return (word.startIndex.utf16Offset(in: words)..<word.endIndex.utf16Offset(in: words), link)
    }
}

extension RichText {
    /// With every address written in it made a link; code and links stay as they are.
    public func linkingAddresses() -> RichText {
        var out = RichText()
        for run in runs {
            guard run.link == nil, !run.style.contains(.code) else {
                out.append(run)
                continue
            }
            var rest = run.text.startIndex
            for match in run.text.matches(of: #/\S+/#) {
                let word = Typing.bare(match.output)
                guard let link = Typing.address(word) else { continue }
                out.append(.init(String(run.text[rest..<word.startIndex]), run.style))
                out.append(.init(String(word), run.style, link: link))
                rest = word.endIndex
            }
            out.append(.init(String(run.text[rest...]), run.style))
        }
        return out
    }
}

extension Minutes.Block {
    /// With the addresses in its words and cells made links.
    public func linkingAddresses() -> Minutes.Block {
        var block = self
        block.text = text.linkingAddresses()
        block.rows = rows.map { $0.map { $0.linkingAddresses() } }
        return block
    }
}
