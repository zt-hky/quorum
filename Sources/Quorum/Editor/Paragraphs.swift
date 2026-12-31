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
    static let quiet = NSColor(Ink.quiet), warning = NSColor(Ink.warning), fill = NSColor(Ink.fill)
    static let hairline = ink(0.09), wash = ink(0.04), code = ink(0.07), chip = ink(0.06)
    /// Behind what is chosen, behind selected words and behind what the pointer is on.
    static let chosen = accent(0.13), selection = accent(0.22), hover = ink(0.045)
    static let link = NSColor(Ink.mine), underline = accent(0.4)

    private static func accent(_ alpha: CGFloat) -> NSColor {
        NSColor(name: nil) { look in
            var tone = NSColor.black
            look.performAsCurrentDrawingAppearance { tone = NSColor(Ink.mine).usingColorSpace(.sRGB) ?? tone }
            return tone.withAlphaComponent(alpha)
        }
    }

    /// Black on light and white on dark, this strong; the alpha of a system colour would keep the look it was made in.
    private static func ink(_ alpha: CGFloat) -> NSColor {
        NSColor(name: nil) { ($0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor.white : .black).withAlphaComponent(alpha) }
    }
}

/// The type of the document. Text styles, so that it follows the text size set in macOS.
enum Fonts {
    static func font(_ style: NSFont.TextStyle, _ weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: style).pointSize, weight: weight)
    }

    /// A point more than the lists and buttons around the page.
    static func larger(_ style: NSFont.TextStyle, _ weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.systemFont(ofSize: NSFont.preferredFont(forTextStyle: style).pointSize + 1, weight: weight)
    }

    static var reading: NSFont { larger(.body) }
    static var lead: NSFont { font(.title3) }
    /// The owner, the day and the time beside a line.
    static var beside: NSFont { .monospacedDigitSystemFont(ofSize: font(.subheadline).pointSize, weight: .regular) }
}

/// Where things stand, measured from the left edge of the text.
enum Measure {
    static let listStep: CGFloat = 24
    /// The room for a time at the right.
    static let time: CGFloat = 52
    static let cellPadding: CGFloat = 8
    /// How wide the words beside a line are with the room around them.
    static func beside(_ text: String) -> CGFloat { min(ceil((text as NSString).size(withAttributes: [.font: Fonts.beside]).width) + 12, 180) }
    /// The tag of an owner or a day, with its symbol.
    static func chip(_ text: String) -> CGFloat { min(ceil((text as NSString).size(withAttributes: [.font: Fonts.beside]).width) + 30, 220) }
    /// The row of tags under a task that has an owner or a day.
    static let chips: CGFloat = 28
    static func hasChips(_ block: Minutes.Block) -> Bool { block.kind == .task && (block.owner != nil || block.due != nil) }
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
    p.lineSpacing = 3.5
    var font = Fonts.reading
    var color = NSColor.labelColor
    var strike = style.contains(.strikethrough)

    if let cell = box.cell {
        font = Fonts.larger(.body, cell.row == 0 ? .semibold : .regular)
        p.lineSpacing = 2
        if let table = setting.table {
            let text = NSTextTableBlock(table: table, startingRow: cell.row, rowSpan: 1, startingColumn: cell.column, columnSpan: 1)
            text.setWidth(Measure.cellPadding, type: .absoluteValueType, for: .padding)
            text.setWidth(2, type: .absoluteValueType, for: .padding, edge: .minY)
            text.setWidth(2, type: .absoluteValueType, for: .padding, edge: .maxY)
            text.verticalAlignment = .topAlignment
            p.textBlocks = [text]
        }
        p.paragraphSpacing = 4
        p.paragraphSpacingBefore = 4
    } else {
        var indent: CGFloat = 0
        switch block.kind {
        case .title:
            font = Fonts.font(.title2, .bold)
            (p.paragraphSpacingBefore, p.paragraphSpacing) = (22, 5)
        case .heading:
            font = Fonts.larger(.title3, .bold)
            // Beside the symbol of a section the minutes came with.
            indent = block.part == nil ? 0 : Measure.listStep
            (p.paragraphSpacingBefore, p.paragraphSpacing) = (20, 4)
        case .subheading:
            font = Fonts.larger(.headline, .semibold)
            (p.paragraphSpacingBefore, p.paragraphSpacing) = (14, 3)
        case .paragraph:
            p.paragraphSpacing = 5
            indent = CGFloat(block.indent) * Measure.listStep
        case .bullet, .numbered:
            p.paragraphSpacing = 3
            indent = CGFloat(block.indent + 1) * Measure.listStep
        case .task:
            indent = CGFloat(block.indent + 1) * Measure.listStep
            (p.paragraphSpacingBefore, p.paragraphSpacing) = (3, Measure.hasChips(block) ? Measure.chips + 7 : 8)
            if block.done {
                color = Pen.quiet
                strike = true
            }
        case .quote:
            indent = 14
            (p.paragraphSpacingBefore, p.paragraphSpacing) = (4, 7)
        case .divider:
            p.minimumLineHeight = 18
            p.paragraphSpacing = 3
        case .table: break
        }
        if setting.afterTable { p.paragraphSpacingBefore = max(p.paragraphSpacingBefore, 12) }
        (p.headIndent, p.firstLineHeadIndent) = (indent, indent)
        p.tailIndent = block.t == nil ? 0 : -Measure.time
        if setting.inSummary, block.kind == .paragraph {
            font = Fonts.lead
            p.lineSpacing = 4
        }
    }

    if style.contains(.code) { font = .monospacedSystemFont(ofSize: font.pointSize * 0.9, weight: codeWeight(box)) }
    if style.contains(.bold) { font = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask) }
    if style.contains(.italic) { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
    var out: [NSAttributedString.Key: Any] = [.block: box, .font: font, .foregroundColor: color, .paragraphStyle: p]
    if !style.isEmpty { out[.inlineStyle] = style.rawValue }
    if style.contains(.underline) { out[.underlineStyle] = NSUnderlineStyle.single.rawValue }
    if strike {
        out[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
        out[.strikethroughColor] = color
    }
    if style.contains(.code) { out[.backgroundColor] = Pen.code }
    if style.contains(.highlight) { out[.backgroundColor] = NSColor.systemYellow.withAlphaComponent(0.35) }
    if let link {
        out[.linkTarget] = link
        if let url = URL(string: link) { out[.link] = url }
    }
    return out
}

/// Code in a heading stays as heavy as the heading.
private func codeWeight(_ box: BlockBox) -> NSFont.Weight {
    box.block.kind.isHeading || box.cell?.row == 0 ? .semibold : .regular
}
