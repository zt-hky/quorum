import Foundation

// What other apps put on the pasteboard, as blocks: HTML from web apps and office apps, and text written as Markdown.

extension Minutes.Block {
    /// Nil when the text has nothing of Markdown in it, so that it is pasted as it is.
    public static func markdown(_ text: String) -> [Minutes.Block]? {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        var out: [Minutes.Block] = [], marked = false
        // The indents of the list items above, to find the level of the next one.
        var levels: [Int] = []
        var i = 0
        while i < lines.count {
            let raw = lines[i], line = raw.trimmingCharacters(in: .whitespaces)
            i += 1
            if line.isEmpty { continue }
            if line.hasPrefix("|"), i < lines.count, isRule(lines[i]) {
                var rows = [cells(line)]
                i += 1
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    rows.append(cells(lines[i].trimmingCharacters(in: .whitespaces)))
                    i += 1
                }
                let columns = rows.map(\.count).max() ?? 0
                out.append(.table(rows.map { $0 + Array(repeating: RichText(), count: columns - $0.count) }))
                marked = true
                levels = []
                continue
            }
            if let m = line.firstMatch(of: #/^(#{1,6})\s+(.*)$/#) {
                out.append(.init(m.1.count == 1 ? .title : m.1.count == 2 ? .heading : .subheading, inline(String(m.2))))
                marked = true
            } else if line.wholeMatch(of: #/(-\s*){3,}|(\*\s*){3,}|(_\s*){3,}/#) != nil {
                out.append(.init(.divider))
                marked = true
            } else if let m = line.firstMatch(of: #/^>\s?(.*)$/#) {
                out.append(.init(.quote, inline(String(m.1))))
                marked = true
            } else if let m = line.firstMatch(of: #/^(?:(?<bullet>[-*+•◦])\s+(?:\[(?<box>[ xX]?)\]\s+)?|(?<number>\d{1,3})[.)]\s+|(?<glyph>[☐☑])\s*|\[(?<bare>[ xX]?)\]\s+)(?<rest>.*)$/#) {
                let width = raw.prefix(while: { $0 == " " || $0 == "\t" }).reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
                while let last = levels.last, last > width { levels.removeLast() }
                if levels.last != width { levels.append(width) }
                var block = Minutes.Block(m.number != nil ? .numbered : .bullet, inline(String(m.rest)), indent: min(levels.count - 1, deepest))
                if let box = m.box ?? m.bare { (block.kind, block.done) = (.task, box.lowercased() == "x") }
                if let glyph = m.glyph { (block.kind, block.done) = (.task, glyph == "☑") }
                out.append(block)
                marked = true
                continue
            } else {
                let text = inline(line)
                if text.plain != line { marked = true }
                out.append(.init(.paragraph, text))
            }
            levels = []
        }
        return marked ? out : nil
    }

    private static func isRule(_ line: String) -> Bool {
        line.trimmingCharacters(in: .whitespaces).wholeMatch(of: #/\|?(\s*:?-+:?\s*\|)+(\s*:?-+:?\s*)?/#) != nil
    }

    private static func cells(_ line: String) -> [RichText] {
        var cells: [String] = [""], escaped = false
        for c in line.dropFirst() {
            if escaped {
                if c != "|" { cells[cells.count - 1].append("\\") }
                cells[cells.count - 1].append(c)
                escaped = false
            } else if c == "\\" {
                escaped = true
            } else if c == "|" {
                cells.append("")
            } else {
                cells[cells.count - 1].append(c)
            }
        }
        if cells.last?.trimmingCharacters(in: .whitespaces).isEmpty == true { cells.removeLast() }
        return cells.map { inline($0.trimmingCharacters(in: .whitespaces).replacing(#/<br\s*/?>/#, with: "\n")) }
    }

    /// Marks around words as styles. A mark without its pair stays as it was written.
    static func inline(_ text: String, _ style: RichText.Style = [], link: String? = nil) -> RichText {
        var out = RichText(), plain = "", rest = text[...]
        func flush() {
            out.append(.init(plain, style, link: link))
            plain = ""
        }
        let marks: [(open: String, close: String, style: RichText.Style)] = [
            ("**", "**", .bold), ("__", "__", .bold), ("~~", "~~", .strikethrough), ("==", "==", .highlight),
            ("<mark>", "</mark>", .highlight), ("<u>", "</u>", .underline), ("*", "*", .italic), ("_", "_", .italic),
        ]
        scan: while let c = rest.first {
            if c == "\\", let next = rest.dropFirst().first, next.isASCII, next.isPunctuation || next.isSymbol {
                plain.append(next)
                rest = rest.dropFirst(2)
                continue
            }
            if c == "`", let end = rest.dropFirst().firstIndex(of: "`"), end > rest.index(after: rest.startIndex) {
                flush()
                out.append(.init(String(rest[rest.index(after: rest.startIndex)..<end]), style.union(.code), link: link))
                rest = rest[rest.index(after: end)...]
                continue
            }
            if c == "[", link == nil, let m = rest.firstMatch(of: #/^\[([^\]]*)\]\(([^)\s]+)\)/#) {
                flush()
                out.append(inline(String(m.1), style, link: String(m.2)))
                rest = rest[m.range.upperBound...]
                continue
            }
            for mark in marks where rest.hasPrefix(mark.open) {
                let inside = rest.dropFirst(mark.open.count)
                // An underscore inside a word is part of it, as in file names.
                if mark.open.hasPrefix("_"), plain.last?.isLetter == true || plain.last?.isNumber == true { break }
                guard let end = inside.range(of: mark.close), end.lowerBound > inside.startIndex, inside.first?.isWhitespace != true,
                      inside[..<end.lowerBound].last?.isWhitespace != true else { continue }
                flush()
                out.append(inline(String(inside[..<end.lowerBound]), style.union(mark.style), link: link))
                rest = inside[end.upperBound...]
                continue scan
            }
            plain.append(c)
            rest = rest.dropFirst()
        }
        flush()
        return out
    }
}

// For the editor of the Mac; an iPhone has no XMLDocument.
#if os(macOS)
extension Minutes.Block {
    /// HTML of Notion, Google Docs and Sheets, Word and web pages: headings, lists, tasks, quotes, tables and styles.
    public static func html(_ html: String) -> [Minutes.Block] {
        // The tidying of Foundation reads text without a stated encoding as Latin-1, and drops what it does not know.
        var source = html.replacingOccurrences(of: "<meta[^>]*>", with: "", options: [.regularExpression, .caseInsensitive])
        source = source.unicodeScalars.map { $0.isASCII ? String($0) : "&#\($0.value);" }.joined()
        guard let document = try? XMLDocument(xmlString: source, options: [.documentTidyHTML]), let root = document.rootElement() else { return [] }
        var reader = HTMLReader()
        reader.read(root, .init())
        reader.close()
        return reader.blocks
    }
}

private struct HTMLReader {
    struct Context {
        var style: RichText.Style = []
        var link: String?
        var list: Minutes.Block.Kind = .bullet
        var depth = -1
        var quoted = false
        var preformatted = false
    }

    var blocks: [Minutes.Block] = []
    private var open: Minutes.Block?

    mutating func close() {
        if var block = open {
            block.text = block.text.trimmed
            if !block.text.isEmpty { blocks.append(block) }
        }
        open = nil
    }

    private mutating func begin(_ block: Minutes.Block) {
        close()
        open = block
    }

    private mutating func add(_ text: String, _ context: Context) {
        var text = text
        if !context.preformatted {
            text = text.replacing(#/[ \t\r\n]+/#, with: " ")
            if text.hasPrefix(" "), open?.text.plain.last.map({ $0.isWhitespace }) ?? true { text.removeFirst() }
        }
        guard !text.isEmpty else { return }
        if open == nil { open = .init(context.quoted ? .quote : .paragraph) }
        open?.text.append(.init(text.replacingOccurrences(of: "\u{a0}", with: " "), context.style, link: context.link))
    }

    mutating func read(_ node: XMLNode, _ context: Context) {
        guard let element = node as? XMLElement else {
            if node.kind == .text { add(node.stringValue ?? "", context) }
            return
        }
        var context = context
        let name = element.localName?.lowercased() ?? ""
        func attribute(_ name: String) -> String? { element.attribute(forName: name)?.stringValue }
        let css = Self.css(attribute("style"))
        if css["display"] == "none" || css["mso-list"] == "ignore" { return }
        if let weight = css["font-weight"] {
            // Google Docs wraps a whole copy in <b> that is not bold.
            if weight == "bold" || (Int(weight) ?? 0) >= 600 { context.style.insert(.bold) } else { context.style.remove(.bold) }
        }
        if css["font-style"] == "italic" { context.style.insert(.italic) }
        let decoration = (css["text-decoration"] ?? "") + " " + (css["text-decoration-line"] ?? "")
        if decoration.contains("underline"), name != "a" { context.style.insert(.underline) }
        if decoration.contains("line-through") { context.style.insert(.strikethrough) }
        if let back = css["background-color"] ?? css["background"], name == "span", !["transparent", "#ffffff", "white", "rgb(255, 255, 255)", "inherit", "none"].contains(back) {
            context.style.insert(.highlight)
        }
        func children(_ context: Context) {
            for child in element.children ?? [] { read(child, context) }
        }

        switch name {
        case "head", "script", "style", "title", "img", "svg", "button": return
        case "b", "strong":
            if css["font-weight"] == nil { context.style.insert(.bold) }
            children(context)
        case "i", "em", "cite":
            context.style.insert(.italic)
            children(context)
        case "u", "ins":
            context.style.insert(.underline)
            children(context)
        case "s", "strike", "del":
            context.style.insert(.strikethrough)
            children(context)
        case "code", "kbd", "samp", "tt":
            // A block of preformatted text is not words set as code.
            if !context.preformatted { context.style.insert(.code) }
            children(context)
        case "mark":
            context.style.insert(.highlight)
            children(context)
        case "a":
            if let href = attribute("href"), href.contains(":"), !href.hasPrefix("javascript:") { context.link = href }
            children(context)
        case "br":
            open?.text.append(.init("\n"))
        case "pre":
            context.preformatted = true
            close()
            children(context)
            close()
        case "h1", "h2", "h3", "h4", "h5", "h6":
            begin(.init(name == "h1" ? .title : name == "h2" ? .heading : .subheading))
            context.style.remove(.bold)
            children(context)
            close()
        case "p", "div", "section", "article", "header", "footer", "dt", "dd":
            // A paragraph inside a list item is the item's own text.
            if open?.kind.isList == true, context.depth >= 0 {
                if open?.text.isEmpty == false { open?.text.append(.init("\n")) }
                children(context)
                return
            }
            var block = Minutes.Block(context.quoted ? .quote : .paragraph)
            // Word writes lists as paragraphs with a marker of their own.
            if let list = css["mso-list"] {
                let level = list.firstMatch(of: #/level(\d)/#).flatMap { Int($0.1) } ?? 1
                let marker = element.stringValue?.trimmingCharacters(in: .whitespaces).first
                block = .init(marker?.isNumber == true ? .numbered : .bullet, indent: min(level - 1, Minutes.Block.deepest))
            }
            begin(block)
            children(context)
            close()
        case "blockquote":
            close()
            context.quoted = true
            children(context)
            close()
        case "hr":
            close()
            blocks.append(.init(.divider))
        case "ul", "ol":
            close()
            context.list = name == "ol" ? .numbered : .bullet
            context.depth += 1
            children(context)
            close()
        case "li":
            var block = Minutes.Block(context.list, indent: min(max(context.depth, 0), Minutes.Block.deepest))
            context.depth = max(context.depth, 0)
            if let level = attribute("aria-level").flatMap(Int.init) { block.indent = min(max(level - 1, 0), Minutes.Block.deepest) }
            if let checked = attribute("aria-checked") ?? attribute("data-checked") {
                (block.kind, block.done) = (.task, checked == "true" || checked == "1")
            }
            begin(block)
            children(context)
            close()
        case "input":
            if attribute("type")?.lowercased() == "checkbox", open != nil {
                open?.kind = .task
                open?.done = element.attribute(forName: "checked") != nil
            }
        case "table":
            close()
            table(element, context)
        default:
            children(context)
        }
    }

    private mutating func table(_ element: XMLElement, _ context: Context) {
        var rows: [XMLElement] = []
        func find(_ element: XMLElement) {
            for case let child as XMLElement in element.children ?? [] {
                let name = child.localName?.lowercased()
                if name == "tr" { rows.append(child) } else if name != "table" { find(child) }
            }
        }
        find(element)
        let cells = rows.map { row in
            (row.children ?? []).compactMap { $0 as? XMLElement }.filter { ["td", "th"].contains($0.localName?.lowercased()) }
        }
        let columns = cells.map(\.count).max() ?? 0
        // A table of one cell or one column only sets out a page.
        guard columns > 1 else {
            for cell in cells.joined() { read(cell, context) }
            close()
            return
        }
        let texts = cells.map { row -> [RichText] in
            var out = row.map { cell -> RichText in
                var reader = HTMLReader()
                var inner = context
                if cell.localName?.lowercased() == "th" { inner.style.remove(.bold) }
                for child in cell.children ?? [] { reader.read(child, inner) }
                reader.close()
                var text = RichText()
                for block in reader.blocks {
                    if !text.isEmpty { text.append(.init("\n")) }
                    text.append(block.text)
                }
                return text
            }
            out += Array(repeating: RichText(), count: columns - out.count)
            return out
        }
        if !texts.isEmpty { blocks.append(.table(texts)) }
    }

    private static func css(_ style: String?) -> [String: String] {
        var out: [String: String] = [:]
        for rule in (style ?? "").split(separator: ";") {
            let pair = rule.split(separator: ":", maxSplits: 1)
            if pair.count == 2 { out[pair[0].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()] = pair[1].trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        }
        return out
    }
}
#endif
