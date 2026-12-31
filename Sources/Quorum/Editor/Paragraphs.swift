import AppKit
import QuorumCore
import SwiftUI

// The minutes as one text of paragraphs. Every paragraph ends with a line break that carries what it is, so that an empty one
// knows too. What is seen (fonts, indents) is made from that and from the styles of the words, and never read back.

extension NSAttributedString.Key {
    static let block = NSAttributedString.Key("quorumBlock")
    static let inlineStyle = NSAttributedString.Key("quorumStyle")
    static let linkTarget = NSAttributedString.Key("quorumLink")
    /// What a paragraph was set as; another value means it has to be set again.
    static let setAs = NSAttributedString.Key("quorumSetAs")
}

/// Which cell of which table a paragraph is.
struct Cell: Hashable {
    var table: UUID
    var row: Int
    var column: Int
    var columns: Int
}

/// What a paragraph is: the block without its words.
final class BlockBox: NSObject {
    let block: Minutes.Block
    let cell: Cell?

    init(_ block: Minutes.Block, cell: Cell? = nil) {
        var block = block
        block.text = RichText()
        block.rows = []
        self.block = block
        self.cell = cell
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? BlockBox else { return false }
        return other.block == block && other.cell == cell
    }

    override var hash: Int {
        var hasher = Hasher()
        hasher.combine(block)
        hasher.combine(cell)
        return hasher.finalize()
    }
}

/// One paragraph of the text.
struct Line {
    /// With the line break at its end.
    var range: NSRange
    var box: BlockBox

    var block: Minutes.Block { box.block }
    var cell: Cell? { box.cell }
    /// Without the line break.
    var words: NSRange { NSRange(location: range.location, length: max(range.length - 1, 0)) }
}

extension NSAttributedString {
    var lines: [Line] {
        var out: [Line] = []
        let text = string as NSString
        var at = 0
        while at < text.length {
            let range = text.paragraphRange(for: NSRange(location: at, length: 0))
            out.append(Line(range: range, box: attribute(.block, at: range.location, effectiveRange: nil) as? BlockBox ?? BlockBox(.init())))
            at = NSMaxRange(range)
        }
        return out
    }

    /// The words of a stretch with their styles.
    func rich(_ range: NSRange) -> RichText {
        var out = RichText()
        enumerateAttributes(in: range) { attributes, range, _ in
            out.append(.init((string as NSString).substring(with: range).replacingOccurrences(of: "\u{2028}", with: "\n").replacingOccurrences(of: "\u{FFFC}", with: ""),
                             .init(rawValue: attributes[.inlineStyle] as? Int ?? 0), link: attributes[.linkTarget] as? String))
        }
        return out
    }

    /// The paragraphs that touch `range`, as blocks. A table counts whole.
    func blocks(_ lines: [Line]) -> [Minutes.Block] {
        var out: [Minutes.Block] = [], table: UUID?
        for line in lines {
            guard let cell = line.cell else {
                var block = line.block
                if block.kind != .divider { block.text = rich(line.words) }
                out.append(block)
                table = nil
                continue
            }
            if table != cell.table {
                out.append(.table([]))
                table = cell.table
            }
            var rows = out[out.count - 1].rows
            while rows.count <= cell.row { rows.append(Array(repeating: RichText(), count: cell.columns)) }
            if cell.column < rows[cell.row].count {
                if !rows[cell.row][cell.column].isEmpty { rows[cell.row][cell.column].append(.init("\n")) }
                rows[cell.row][cell.column].append(rich(line.words))
            }
            out[out.count - 1].rows = rows
        }
        return out
    }

    /// The whole document, without the empty paragraphs at its end.
    var document: [Minutes.Block] {
        var out = blocks(lines)
        while let last = out.last, last == Minutes.Block() { out.removeLast() }
        return out
    }
}

/// Words with their styles as they go into a paragraph.
func attributed(_ text: RichText, _ box: BlockBox) -> NSMutableAttributedString {
    let out = NSMutableAttributedString()
    for run in text.runs {
        var attributes: [NSAttributedString.Key: Any] = [.block: box]
        if !run.style.isEmpty { attributes[.inlineStyle] = run.style.rawValue }
        if let link = run.link { attributes[.linkTarget] = link }
        out.append(NSAttributedString(string: run.text.replacingOccurrences(of: "\n", with: "\u{2028}"), attributes: attributes))
    }
    return out
}

func paragraph(_ text: RichText, _ box: BlockBox) -> NSMutableAttributedString {
    let out = attributed(text, box)
    out.append(NSAttributedString(string: "\n", attributes: [.block: box]))
    return out
}

/// The paragraphs of blocks, each with its line break.
func paragraphs(_ blocks: [Minutes.Block]) -> NSMutableAttributedString {
    let out = NSMutableAttributedString()
    for block in blocks {
        guard block.kind == .table else {
            out.append(paragraph(block.kind == .divider ? RichText() : block.text, BlockBox(block)))
            continue
        }
        let columns = block.rows.map(\.count).max() ?? 0, id = UUID()
        for (row, cells) in block.rows.enumerated() {
            for column in 0..<columns {
                out.append(paragraph(column < cells.count ? cells[column] : RichText(), BlockBox(.init(.table), cell: Cell(table: id, row: row, column: column, columns: columns))))
            }
        }
    }
    return out
}

/// The colours of Theme for drawing with AppKit.
enum Pen {
    static let mine = NSColor(Ink.mine), theirs = NSColor(Ink.theirs), done = NSColor(Ink.done), quiet = NSColor(Ink.quiet),
               warning = NSColor(Ink.warning), fill = NSColor(Ink.fill), glowMine = NSColor(Ink.glowMine), glowTheirs = NSColor(Ink.glowTheirs)
    static let hairline = NSColor.labelColor.withAlphaComponent(0.09)
    static let wash = NSColor.labelColor.withAlphaComponent(0.055)
}

/// The type of the document. Text styles, so that it follows the text size set in macOS.
enum Fonts {
    static func font(_ style: NSFont.TextStyle, _ weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: style).pointSize, weight: weight)
    }

    static var reading: NSFont { font(.title3) }
    static var lead: NSFont { font(.title2) }
}

/// Where things stand, measured from the left edge of the text.
enum Measure {
    static let listStep: CGFloat = 28
    /// The room for a section's symbol before its heading.
    static let symbol: CGFloat = 36
    static let card: CGFloat = 20
    /// The room for a time at the right.
    static let time: CGFloat = 76
    static let cellPadding: CGFloat = 10
}

/// What the look of a paragraph depends on besides its own block.
struct Setting: Equatable {
    var inSummary = false
    var afterTable = false
    /// The NSTextTable its cells belong to.
    var table: NSTextTable?

    static func == (a: Setting, b: Setting) -> Bool { a.inSummary == b.inSummary && a.afterTable == b.afterTable && a.table === b.table }
}

/// The visible attributes of a paragraph and of a stretch of words in it.
func look(_ box: BlockBox, _ setting: Setting, style: RichText.Style, link: String?) -> [NSAttributedString.Key: Any] {
    let block = box.block
    let p = NSMutableParagraphStyle()
    p.lineSpacing = 3
    var font = Fonts.reading
    var color = NSColor.labelColor
    var strike = style.contains(.strikethrough)

    if let cell = box.cell {
        font = Fonts.font(.body, cell.row == 0 ? .semibold : .regular)
        if let table = setting.table {
            let text = NSTextTableBlock(table: table, startingRow: cell.row, rowSpan: 1, startingColumn: cell.column, columnSpan: 1)
            text.setWidth(Measure.cellPadding, type: .absoluteValueType, for: .padding)
            text.setWidth(2, type: .absoluteValueType, for: .padding, edge: .minY)
            text.setWidth(2, type: .absoluteValueType, for: .padding, edge: .maxY)
            text.verticalAlignment = .topAlignment
            p.textBlocks = [text]
        }
        p.paragraphSpacing = 6
        p.paragraphSpacingBefore = 6
    } else {
        var indent: CGFloat = 0
        switch block.kind {
        case .title:
            font = Fonts.font(.title1, .bold)
            (p.paragraphSpacingBefore, p.paragraphSpacing) = (26, 12)
        case .heading:
            font = Fonts.font(.title2, .bold)
            (p.paragraphSpacingBefore, p.paragraphSpacing) = (34, 14)
            if block.part != nil { indent = Measure.symbol }
        case .subheading:
            font = Fonts.font(.title3, .semibold)
            (p.paragraphSpacingBefore, p.paragraphSpacing) = (18, 8)
        case .paragraph:
            p.paragraphSpacing = 10
            indent = CGFloat(block.indent) * Measure.listStep
        case .bullet, .numbered:
            p.paragraphSpacing = 8
            indent = CGFloat(block.indent + 1) * Measure.listStep
        case .task:
            indent = CGFloat(block.indent + 1) * Measure.listStep + 4
            (p.paragraphSpacingBefore, p.paragraphSpacing) = (2, block.owner != nil || block.due != nil ? 42 : 14)
            if block.done {
                color = Pen.quiet
                strike = true
            }
        case .quote:
            indent = 18
            color = Pen.quiet
            (p.paragraphSpacingBefore, p.paragraphSpacing) = (8, 12)
        case .divider:
            p.minimumLineHeight = 24
            p.paragraphSpacing = 4
        case .table: break
        }
        if setting.afterTable { p.paragraphSpacingBefore = max(p.paragraphSpacingBefore, 18) }
        (p.headIndent, p.firstLineHeadIndent) = (indent, indent)
        if block.t != nil { p.tailIndent = -Measure.time }
        if setting.inSummary {
            if block.kind == .paragraph { font = Fonts.lead; p.lineSpacing = 6 }
            p.headIndent += Measure.card
            p.firstLineHeadIndent += Measure.card
            p.tailIndent -= Measure.card
            if block.kind.isHeading { p.paragraphSpacingBefore = 20 }
        }
    }

    if style.contains(.bold) { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
    if style.contains(.italic) { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
    var out: [NSAttributedString.Key: Any] = [.block: box, .font: font, .foregroundColor: color, .paragraphStyle: p]
    if !style.isEmpty { out[.inlineStyle] = style.rawValue }
    if style.contains(.underline) { out[.underlineStyle] = NSUnderlineStyle.single.rawValue }
    if strike {
        out[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        out[.strikethroughColor] = color
    }
    if style.contains(.highlight) { out[.backgroundColor] = NSColor.systemYellow.withAlphaComponent(0.35) }
    if let link {
        out[.linkTarget] = link
        if let url = URL(string: link) { out[.link] = url }
    }
    return out
}
