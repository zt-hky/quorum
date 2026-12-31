import AppKit
import QuorumCore

/// Blocks as other apps take them, and rich text from other apps as blocks.
enum ClipboardText {
    static func html(_ blocks: [Minutes.Block]) -> String {
        "<meta charset=\"utf-8\">" + NotesHTML.fragment(blocks)
    }

    static func markdown(_ blocks: [Minutes.Block]) -> String {
        Markdown.body(blocks).joined(separator: "\n").trimmingCharacters(in: .newlines)
    }

    static func plain(_ blocks: [Minutes.Block]) -> String {
        if blocks.count == 1, blocks[0].kind == .paragraph, blocks[0].t == nil { return blocks[0].text.plain }
        return MeetingDocument.text(of: blocks)
    }

    /// Rich text as Notes, Pages and Mail put it on the pasteboard: lists, tables, headings by their size, and styles.
    static func blocks(_ text: NSAttributedString) -> [Minutes.Block] {
        let string = text.string as NSString
        guard string.length > 0 else { return [] }
        // The size most of the text has is body text; clearly larger lines are headings.
        var sizes: [CGFloat: Int] = [:]
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: string.length)) { font, range, _ in
            if let font = font as? NSFont { sizes[font.pointSize, default: 0] += range.length }
        }
        let body = sizes.max { $0.value < $1.value }?.key ?? 12
        var out: [Minutes.Block] = [], at = 0
        var table: NSTextTable?
        while at < string.length {
            let range = string.paragraphRange(for: NSRange(location: at, length: 0))
            at = NSMaxRange(range)
            var words = range
            while words.length > 0, CharacterSet.newlines.contains(UnicodeScalar(string.character(at: NSMaxRange(words) - 1)) ?? " ") { words.length -= 1 }
            let style = text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle
            let largest = (words.length > 0 ? text.attribute(.font, at: words.location, effectiveRange: nil) as? NSFont : nil)?.pointSize ?? body
            var block = Minutes.Block()
            if let list = style?.textLists.last {
                let format = list.markerFormat.rawValue
                block.kind = format.contains("decimal") || format.contains("alpha") || format.contains("roman") ? .numbered
                    : format.contains("box") || format.contains("check") ? .task : .bullet
                block.done = format.contains("check")
                block.indent = min((style?.textLists.count ?? 1) - 1, Minutes.Block.deepest)
                // The marker is text in these formats: a tab before and after it.
                let line = string.substring(with: words)
                if let marker = line.range(of: #"^\t[^\t]*\t"#, options: .regularExpression) {
                    let length = line[marker].utf16.count
                    words = NSRange(location: words.location + length, length: words.length - length)
                }
            } else if (style?.headerLevel ?? 0) > 0 || largest >= body * 1.2 {
                let level = style?.headerLevel ?? 0
                block.kind = level == 1 || (level == 0 && largest >= body * 1.7) ? .title : level == 2 || largest >= body * 1.35 ? .heading : .subheading
            }
            var rich = RichText()
            if words.length > 0 {
                text.enumerateAttributes(in: words) { attributes, range, _ in
                    var marks: RichText.Style = []
                    if let font = attributes[.font] as? NSFont {
                        let traits = font.fontDescriptor.symbolicTraits
                        if traits.contains(.bold), !block.kind.isHeading { marks.insert(.bold) }
                        if traits.contains(.italic) { marks.insert(.italic) }
                    }
                    let link = (attributes[.link] as? URL)?.absoluteString ?? attributes[.link] as? String
                    if (attributes[.underlineStyle] as? Int ?? 0) != 0, link == nil { marks.insert(.underline) }
                    if (attributes[.strikethroughStyle] as? Int ?? 0) != 0 { marks.insert(.strikethrough) }
                    rich.append(.init(string.substring(with: range).replacingOccurrences(of: "\u{2028}", with: "\n").replacingOccurrences(of: "\u{FFFC}", with: ""), marks, link: link))
                }
            }
            if let cell = style?.textBlocks.last as? NSTextTableBlock {
                if table !== cell.table {
                    table = cell.table
                    out.append(.table([]))
                }
                var rows = out[out.count - 1].rows
                let columns = max(cell.table.numberOfColumns, cell.startingColumn + 1)
                while rows.count <= cell.startingRow { rows.append(Array(repeating: RichText(), count: columns)) }
                if !rows[cell.startingRow][cell.startingColumn].isEmpty { rows[cell.startingRow][cell.startingColumn].append(.init("\n")) }
                rows[cell.startingRow][cell.startingColumn].append(rich)
                out[out.count - 1].rows = rows
                continue
            }
            table = nil
            block.text = rich
            if !rich.isBlank || block.kind.isList { out.append(block) }
        }
        return out
    }
}
