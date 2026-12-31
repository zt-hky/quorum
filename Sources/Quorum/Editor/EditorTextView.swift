import AppKit
import QuorumCore
import SwiftUI

/// The text of the minutes. What is not words (bullets, numbers, circles, symbols, cards, times, owners, days) it draws beside
/// them and answers clicks on; none of it is part of the text.
final class EditorTextView: NSTextView {
    weak var controller: DocumentController?
    /// Room left of the text for the handle.
    var gutter: CGFloat = 0
    /// While the mouse selects, the bar over the selection waits.
    private(set) var isSelecting = false
    private var storageKept: NSTextStorage?
    private var hovered: CGPoint?
    private var popover: NSPopover?
    /// Where a dragged block would go: before this paragraph.
    private var dropTarget: Int?
    private var ticking: (location: Int, since: Date)?
    private var lastWidth: CGFloat = 0

    static let top: CGFloat = 18

    static func make(gutter: CGFloat, editable: Bool) -> EditorTextView {
        let storage = NSTextStorage(), layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        let view = EditorTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 100), textContainer: container)
        view.storageKept = storage
        view.gutter = gutter
        view.textContainerInset = NSSize(width: gutter, height: top)
        view.isEditable = editable
        view.isSelectable = true
        view.isRichText = true
        view.allowsUndo = editable
        view.importsGraphics = false
        view.drawsBackground = false
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.usesFontPanel = false
        view.usesRuler = false
        view.usesFindBar = true
        view.isIncrementalSearchingEnabled = true
        view.isContinuousSpellCheckingEnabled = editable
        // Three hyphens make a divider.
        view.isAutomaticDashSubstitutionEnabled = false
        view.linkTextAttributes = [.foregroundColor: NSColor.linkColor, .underlineStyle: NSUnderlineStyle.single.rawValue, .cursor: NSCursor.pointingHand]
        view.selectedTextAttributes = [.backgroundColor: Pen.mine.withAlphaComponent(0.22)]
        view.insertionPointColor = Pen.fill
        view.setAccessibilityLabel(tr("Minutes"))
        return view
    }

    // MARK: Size

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard abs(newSize.width - lastWidth) > 0.5 else { return }
        lastWidth = newSize.width
        measure()
    }

    private func measure() {
        guard let layoutManager, let textContainer else { return }
        layoutManager.ensureLayout(for: textContainer)
        controller?.heightChanged(ceil(layoutManager.usedRect(for: textContainer).maxY) + textContainerInset.height * 2)
    }

    /// After the text or what stands around it changed.
    func changed() {
        measure()
        controller?.updateSelection()
        needsDisplay = true
    }

    // MARK: Geometry

    /// The part of the view text stands in.
    private var column: CGRect { CGRect(x: textContainerOrigin.x, y: 0, width: textContainer?.size.width ?? bounds.width, height: bounds.height) }

    private struct Place {
        /// Baseline of the first line and of the last.
        var first: CGFloat, last: CGFloat
        /// Under the last line of text, and under the space after the paragraph.
        var bottom: CGFloat, end: CGFloat
        /// Where the first line's text ends.
        var firstMaxX: CGFloat
        var font: NSFont
        /// Middle of the first line.
        var middle: CGFloat { first - font.capHeight / 2 }
    }

    private func place(_ line: Line) -> Place {
        let layout = layoutManager!, origin = textContainerOrigin
        let glyphs = layout.glyphRange(forCharacterRange: line.range, actualCharacterRange: nil)
        let font = textStorage!.attribute(.font, at: line.range.location, effectiveRange: nil) as? NSFont ?? Fonts.reading
        let start = min(glyphs.location, max(layout.numberOfGlyphs - 1, 0)), end = max(NSMaxRange(glyphs) - 1, start)
        var firstRange = NSRange()
        let first = layout.lineFragmentRect(forGlyphAt: start, effectiveRange: &firstRange)
        let last = layout.lineFragmentRect(forGlyphAt: end, effectiveRange: nil)
        let used = layout.lineFragmentUsedRect(forGlyphAt: start, effectiveRange: nil)
        let baseline = first.minY + layout.location(forGlyphAt: start).y + origin.y
        let lastBaseline = last.minY + layout.location(forGlyphAt: end).y + origin.y
        return Place(first: baseline, last: lastBaseline, bottom: lastBaseline - font.descender, end: last.maxY + origin.y, firstMaxX: used.maxX + origin.x, font: font)
    }

    /// The first line of a paragraph, the whole width of the column.
    func lineRect(_ line: Line) -> CGRect {
        let place = place(line)
        return CGRect(x: column.minX + CGFloat(line.block.indent) * Measure.listStep, y: place.first - place.font.ascender, width: column.width,
                      height: place.font.ascender - place.font.descender)
    }

    /// Around the characters of a range.
    func rect(of range: NSRange) -> CGRect {
        guard let layoutManager, let textContainer else { return .zero }
        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        return layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer).offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }

    private struct Table {
        var lines: ClosedRange<Int>
        var bounds: CGRect
        var rows: [ClosedRange<CGFloat>]
        var columns: [ClosedRange<CGFloat>]
    }

    private func tableFrame(_ span: ClosedRange<Int>, _ lines: [Line]) -> Table? {
        let layout = layoutManager!, origin = textContainerOrigin
        var rows: [Int: ClosedRange<CGFloat>] = [:], columns: [Int: ClosedRange<CGFloat>] = [:], bounds = CGRect.null
        for i in span {
            guard let cell = lines[i].cell,
                  let style = textStorage!.attribute(.paragraphStyle, at: lines[i].range.location, effectiveRange: nil) as? NSParagraphStyle,
                  let block = style.textBlocks.first else { return nil }
            let glyph = layout.glyphIndexForCharacter(at: lines[i].range.location)
            let rect = layout.boundsRect(for: block, at: glyph, effectiveRange: nil).offsetBy(dx: origin.x, dy: origin.y)
            guard !rect.isEmpty else { return nil }
            bounds = bounds.union(rect)
            rows[cell.row] = min(rows[cell.row]?.lowerBound ?? rect.minY, rect.minY)...max(rows[cell.row]?.upperBound ?? rect.maxY, rect.maxY)
            columns[cell.column] = min(columns[cell.column]?.lowerBound ?? rect.minX, rect.minX)...max(columns[cell.column]?.upperBound ?? rect.maxX, rect.maxX)
        }
        return Table(lines: span, bounds: bounds, rows: rows.sorted { $0.key < $1.key }.map(\.value), columns: columns.sorted { $0.key < $1.key }.map(\.value))
    }

    // MARK: What is drawn beside the words

    private enum Kind: Equatable {
        case card, table(header: CGFloat, rows: [CGFloat], columns: [CGFloat]), bullet(Int), number(Int), check(done: Bool), symbol(Output.Part),
             progress(done: Int, of: Int), quote, divider, hairline, time(Double), owner(String?), due(String?, overdue: Bool), handle, addRow, addColumn, drop
    }

    private struct Item {
        var kind: Kind
        var rect: CGRect
        /// The paragraph it belongs to.
        var line: Int
    }

    private func items() -> [Item] {
        guard let controller, let storage = textStorage, storage.length > 0, layoutManager != nil else { return [] }
        let lines = storage.lines, column = column, numbers = Minutes.Block.numbers(lines.map(\.block))
        var out: [Item] = [], card: (rect: CGRect, line: Int)?
        let selection = window?.firstResponder === self ? selectedRange() : NSRange(location: NSNotFound, length: 0)

        func closeCard() {
            if let card { out.insert(Item(kind: .card, rect: card.rect.insetBy(dx: 0, dy: -16), line: card.line), at: 0) }
            card = nil
        }

        var i = 0
        while i < lines.count {
            let line = lines[i], block = line.block
            if line.cell != nil {
                let span = controller.unit(at: i, in: lines)
                if let table = tableFrame(span, lines) {
                    out.append(Item(kind: .table(header: table.rows.first?.upperBound ?? table.bounds.minY, rows: table.rows.dropFirst().map(\.lowerBound),
                                                 columns: table.columns.dropFirst().map(\.lowerBound)), rect: table.bounds, line: i))
                    if isEditable, let hovered, table.bounds.insetBy(dx: -24, dy: -20).contains(hovered) {
                        out.append(Item(kind: .handle, rect: CGRect(x: column.minX - 24, y: table.bounds.minY + 4, width: 18, height: 22), line: i))
                        out.append(Item(kind: .addColumn, rect: CGRect(x: table.bounds.maxX + 4, y: table.bounds.minY, width: 16, height: table.bounds.height), line: span.upperBound))
                        out.append(Item(kind: .addRow, rect: CGRect(x: table.bounds.minX, y: table.bounds.maxY + 3, width: table.bounds.width, height: 14), line: span.upperBound))
                    }
                }
                i = span.upperBound + 1
                continue
            }
            let place = place(line)
            let inSummary = (storage.attribute(.setAs, at: line.range.location, effectiveRange: nil) as? SetAs)?.setting.inSummary == true
            let style = storage.attribute(.paragraphStyle, at: line.range.location, effectiveRange: nil) as? NSParagraphStyle
            let textX = column.minX + (style?.headIndent ?? 0)
            let right = column.maxX - (inSummary ? Measure.card - 4 : 0)

            if block.kind == .title || block.kind == .heading { closeCard() }
            if inSummary {
                let rect = CGRect(x: column.minX, y: place.first - place.font.ascender, width: column.width, height: place.bottom - place.first + place.font.ascender)
                card = (card?.rect.union(rect) ?? rect, card?.line ?? i)
            }

            switch block.kind {
            case .bullet: out.append(Item(kind: .bullet(block.indent), rect: CGRect(x: textX - 18, y: place.middle - 4, width: 8, height: 8), line: i))
            case .numbered: out.append(Item(kind: .number(numbers[i]), rect: CGRect(x: textX - 40, y: place.first, width: 33, height: 0), line: i))
            case .task:
                out.append(Item(kind: .check(done: block.done), rect: CGRect(x: textX - 32, y: place.middle - 12, width: 24, height: 24), line: i))
                if i + 1 < lines.count, lines[i + 1].block.kind == .task, lines[i + 1].cell == nil {
                    out.append(Item(kind: .hairline, rect: CGRect(x: textX, y: place.end - 7, width: column.maxX - textX, height: 1), line: i))
                }
                let overdue = !block.done && block.dueDate.map { $0 < Self.today } == true
                if block.owner != nil || block.due != nil {
                    var x = textX
                    let y = place.bottom + 7
                    if block.owner != nil || isEditable {
                        let width = ownerWidth(block.owner)
                        out.append(Item(kind: .owner(block.owner), rect: CGRect(x: x, y: y, width: width, height: 24), line: i))
                        x += width + Space.s
                    }
                    if block.due != nil || isEditable {
                        out.append(Item(kind: .due(block.due, overdue: overdue), rect: CGRect(x: x, y: y, width: dueWidth(block.due), height: 24), line: i))
                    }
                } else if isEditable {
                    // Offered beside the line under the pointer or the caret, where it has room.
                    let near = hovered.map { $0.y >= place.first - place.font.ascender - 4 && $0.y < place.end } == true || NSLocationInRange(selection.location, line.range)
                    let edge = right - (block.t == nil ? 0 : Measure.time - 8)
                    let widths = (ownerWidth(nil), dueWidth(nil)), x = edge - widths.0 - widths.1 - Space.s
                    if near, place.firstMaxX + Space.m < x {
                        out.append(Item(kind: .owner(nil), rect: CGRect(x: x, y: place.middle - 12, width: widths.0, height: 24), line: i))
                        out.append(Item(kind: .due(nil, overdue: false), rect: CGRect(x: x + widths.0 + Space.s, y: place.middle - 12, width: widths.1, height: 24), line: i))
                    }
                }
            case .quote:
                out.append(Item(kind: .quote, rect: CGRect(x: textX - 16, y: place.first - place.font.ascender, width: 3, height: place.bottom - place.first + place.font.ascender), line: i))
            case .divider:
                out.append(Item(kind: .divider, rect: CGRect(x: column.minX, y: place.middle, width: column.width, height: 1), line: i))
            case .heading where block.part != nil:
                out.append(Item(kind: .symbol(block.part!), rect: CGRect(x: textX - Measure.symbol, y: place.middle - 12, width: 24, height: 24), line: i))
                if block.part == .actions {
                    var done = 0, total = 0
                    for other in lines[(i + 1)...] {
                        if other.block.kind == .title || other.block.kind == .heading { break }
                        if other.block.kind == .task, other.cell == nil, other.words.length > 0 {
                            total += 1
                            if other.block.done { done += 1 }
                        }
                    }
                    if total > 0 { out.append(Item(kind: .progress(done: done, of: total), rect: CGRect(x: right - 110, y: place.middle - 9, width: 110, height: 18), line: i)) }
                }
            default: break
            }
            if let t = block.t {
                let width = timeWidth(t)
                out.append(Item(kind: .time(t), rect: CGRect(x: right - width, y: place.middle - 11, width: width, height: 22), line: i))
            }
            if isEditable, let hovered, hovered.y >= place.first - place.font.ascender - 3, hovered.y <= place.bottom + 3 {
                out.append(Item(kind: .handle, rect: CGRect(x: column.minX - 24, y: place.middle - 11, width: 18, height: 22), line: i))
            }
            i += 1
        }
        closeCard()
        if let dropTarget {
            let y = dropTarget < lines.count ? lineRect(lines[dropTarget]).minY - 5 : lineRect(lines[lines.count - 1]).maxY + 5
            out.append(Item(kind: .drop, rect: CGRect(x: column.minX, y: y - 1.5, width: column.width, height: 3), line: dropTarget))
        }
        return out
    }

    private static var today: String { Date.now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day().dateSeparator(.dash)) }

    private var chipFont: NSFont { Fonts.font(.callout) }
    private var timeFont: NSFont { .monospacedDigitSystemFont(ofSize: Fonts.font(.subheadline).pointSize, weight: .medium) }

    private func width(_ text: String, _ font: NSFont) -> CGFloat { ceil((text as NSString).size(withAttributes: [.font: font]).width) }
    private func ownerWidth(_ owner: String?) -> CGFloat { width(owner ?? tr("Owner"), chipFont) + (owner.flatMap(attendee) == nil ? 34 : 36) }
    private func dueWidth(_ due: String?) -> CGFloat { width(due ?? tr("Date"), chipFont) + 34 }
    private func timeWidth(_ t: Double) -> CGFloat { width(clock(t), timeFont) + 28 }
    private func attendee(_ name: String) -> Attendee? { controller?.attendees.first { $0.name == name } }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let items = items()
        for item in items where item.rect.insetBy(dx: -30, dy: -30).intersects(dirtyRect) { drawUnder(item) }
        // The text view narrows the clip to the text, and what follows stands beside it.
        NSGraphicsContext.saveGraphicsState()
        super.draw(dirtyRect)
        NSGraphicsContext.restoreGraphicsState()
        for item in items where item.rect.insetBy(dx: -30, dy: -30).intersects(dirtyRect) { drawOver(item) }
        drawPlaceholder()
    }

    private func drawUnder(_ item: Item) {
        let rect = item.rect
        switch item.kind {
        case .card:
            // A soft wash of the two colours of a call, with a hairline in them.
            let shape = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: Radius.card, yRadius: Radius.card)
            NSGraphicsContext.saveGraphicsState()
            shape.addClip()
            NSGradient(starting: Pen.glowMine.withAlphaComponent(0.26), ending: Pen.glowTheirs.withAlphaComponent(0.24))?.draw(in: rect, angle: 20)
            NSGraphicsContext.restoreGraphicsState()
            guard let context = NSGraphicsContext.current?.cgContext else { return }
            context.saveGState()
            context.addPath(CGPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerWidth: Radius.card, cornerHeight: Radius.card, transform: nil))
            context.setLineWidth(1)
            context.replacePathWithStrokedPath()
            context.clip()
            NSGradient(starting: Pen.glowMine, ending: Pen.glowTheirs)?.draw(in: rect, angle: 20)
            context.restoreGState()
        case .table(let header, let rows, let columns):
            let shape = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: Radius.chip, yRadius: Radius.chip)
            NSGraphicsContext.saveGraphicsState()
            shape.addClip()
            Pen.glowMine.withAlphaComponent(0.3).setFill()
            NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: header - rect.minY).fill(using: .sourceOver)
            Pen.hairline.setFill()
            for y in rows { NSRect(x: rect.minX, y: y.rounded() - 0.5, width: rect.width, height: 1).fill(using: .sourceOver) }
            for x in columns { NSRect(x: x.rounded() - 0.5, y: rect.minY, width: 1, height: rect.height).fill(using: .sourceOver) }
            NSGraphicsContext.restoreGraphicsState()
            NSColor.labelColor.withAlphaComponent(0.13).setStroke()
            shape.stroke()
        case .quote:
            Pen.mine.withAlphaComponent(0.45).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5).fill()
        case .divider, .hairline:
            Pen.hairline.setFill()
            rect.fill(using: .sourceOver)
        default: break
        }
    }

    private func drawOver(_ item: Item) {
        let rect = item.rect
        switch item.kind {
        case .bullet(let level):
            let dot = NSBezierPath(ovalIn: rect.insetBy(dx: 1.25, dy: 1.25))
            Pen.quiet.set()
            if level % 3 == 1 { dot.lineWidth = 1.2; dot.stroke() } else if level % 3 == 2 { NSBezierPath(rect: rect.insetBy(dx: 1.75, dy: 1.75)).fill() } else { dot.fill() }
        case .number(let number):
            let font = NSFont.monospacedDigitSystemFont(ofSize: Fonts.reading.pointSize, weight: .regular)
            let text = "\(number)." as NSString, size = text.size(withAttributes: [.font: font])
            text.draw(at: NSPoint(x: rect.maxX - size.width, y: rect.minY - font.ascender), withAttributes: [.font: font, .foregroundColor: Pen.quiet])
        case .check(let done):
            drawCheck(done, in: rect.insetBy(dx: 2.5, dy: 2.5), at: item.line)
        case .symbol(let part):
            let (name, color): (String, NSColor) = switch part {
            case .summary: ("text.alignleft", Pen.mine)
            case .decisions: ("checkmark", Pen.done)
            case .actions: ("checklist", Pen.mine)
            case .questions: ("questionmark", Pen.theirs)
            case .topics: ("text.bubble.fill", Pen.quiet)
            case .notes, .transcript: ("square.and.pencil", Pen.quiet)
            }
            color.withAlphaComponent(0.14).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
            drawSymbol(name, color, size: 12, weight: .semibold, center: NSPoint(x: rect.midX, y: rect.midY))
        case .progress(let done, let total):
            let text = "\(done)/\(total)" as NSString, font = timeFont
            let size = text.size(withAttributes: [.font: font])
            text.draw(at: NSPoint(x: rect.maxX - size.width, y: rect.midY - size.height / 2), withAttributes: [.font: font, .foregroundColor: Pen.quiet])
            let bar = NSRect(x: rect.maxX - size.width - Space.s - 64, y: rect.midY - 3, width: 64, height: 6)
            Pen.wash.setFill()
            NSBezierPath(roundedRect: bar, xRadius: 3, yRadius: 3).fill()
            if done > 0 {
                (done == total ? Pen.done : Pen.fill).setFill()
                NSBezierPath(roundedRect: NSRect(x: bar.minX, y: bar.minY, width: max(bar.width * CGFloat(done) / CGFloat(total), 6), height: 6), xRadius: 3, yRadius: 3).fill()
            }
        case .time(let t):
            let isHovered = hovered.map(rect.contains) == true
            (isHovered ? Pen.fill : Pen.wash).setFill()
            capsule(rect)
            let color = isHovered ? NSColor.white : Pen.quiet, label = clock(t) as NSString
            let size = label.size(withAttributes: [.font: timeFont])
            if isHovered { drawSymbol("play.fill", color, size: 7, weight: .regular, center: NSPoint(x: rect.minX + 10, y: rect.midY)) }
            label.draw(at: NSPoint(x: isHovered ? rect.minX + 18 : rect.midX - size.width / 2, y: rect.midY - size.height / 2), withAttributes: [.font: timeFont, .foregroundColor: color])
        case .owner(let name):
            let person = name.flatMap(attendee)
            (hovered.map(rect.contains) == true ? NSColor.labelColor.withAlphaComponent(0.1) : Pen.wash).setFill()
            capsule(rect)
            if let person, let name {
                let circle = NSRect(x: rect.minX + 3, y: rect.midY - 9, width: 18, height: 18)
                NSColor(Ink.of(person.speaker)).setFill()
                NSBezierPath(ovalIn: circle).fill()
                let initial = String(name.split(separator: " ").last?.first ?? "?").uppercased() as NSString
                let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 9.5, weight: .bold), .foregroundColor: NSColor.textBackgroundColor]
                let size = initial.size(withAttributes: attributes)
                initial.draw(at: NSPoint(x: circle.midX - size.width / 2, y: circle.midY - size.height / 2), withAttributes: attributes)
            } else {
                drawSymbol("person", Pen.quiet, size: 11, weight: .regular, center: NSPoint(x: rect.minX + 14, y: rect.midY))
            }
            label(name ?? tr("Owner"), name == nil ? Pen.quiet : .labelColor, x: rect.minX + (person == nil ? 24 : 26), in: rect)
        case .due(let due, let overdue):
            let color = due == nil ? Pen.quiet : overdue ? Pen.warning : Pen.mine
            (due == nil ? Pen.wash : color.withAlphaComponent(0.12)).setFill()
            capsule(rect)
            drawSymbol("calendar", color, size: 11, weight: .regular, center: NSPoint(x: rect.minX + 14, y: rect.midY))
            label(due ?? tr("Date"), color, x: rect.minX + 24, in: rect)
        case .handle:
            if hovered.map(rect.insetBy(dx: -3, dy: -3).contains) == true {
                Pen.wash.setFill()
                NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
            }
            Pen.quiet.withAlphaComponent(0.8).setFill()
            for column in 0..<2 {
                for row in 0..<3 { NSBezierPath(ovalIn: NSRect(x: rect.midX - 4 + CGFloat(column) * 5, y: rect.midY - 6.5 + CGFloat(row) * 5, width: 3, height: 3)).fill() }
            }
        case .addRow, .addColumn:
            let isHovered = hovered.map(rect.contains) == true
            (isHovered ? Pen.fill.withAlphaComponent(0.18) : Pen.wash).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
            drawSymbol("plus", isHovered ? Pen.fill : Pen.quiet, size: 9, weight: .bold, center: NSPoint(x: rect.midX, y: rect.midY))
        case .drop:
            Pen.fill.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5).fill()
        default: break
        }
    }

    private func capsule(_ rect: CGRect) { NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill() }

    private func label(_ text: String, _ color: NSColor, x: CGFloat, in rect: CGRect) {
        let attributes: [NSAttributedString.Key: Any] = [.font: chipFont, .foregroundColor: color]
        let size = (text as NSString).size(withAttributes: attributes)
        (text as NSString).draw(at: NSPoint(x: x, y: rect.midY - size.height / 2), withAttributes: attributes)
    }

    private func drawSymbol(_ name: String, _ color: NSColor, size: CGFloat, weight: NSFont.Weight, center: NSPoint, scale: CGFloat = 1) {
        let configuration = NSImage.SymbolConfiguration(pointSize: size * scale, weight: weight).applying(.init(paletteColors: [color]))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else { return }
        image.draw(in: NSRect(x: center.x - image.size.width / 2, y: center.y - image.size.height / 2, width: image.size.width, height: image.size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private func drawCheck(_ done: Bool, in rect: CGRect, at line: Int) {
        var scale: CGFloat = 1
        if let ticking, textStorage?.lines.indices.contains(line) == true, textStorage!.lines[line].range.location == ticking.location {
            // Grows past its size and settles.
            let progress = min(-ticking.since.timeIntervalSinceNow / 0.3, 1)
            scale = 0.5 + 0.5 * progress + 0.25 * sin(progress * .pi)
        }
        let box = rect.insetBy(dx: rect.width * (1 - scale) / 2, dy: rect.height * (1 - scale) / 2)
        if done {
            Pen.done.setFill()
            NSBezierPath(ovalIn: box).fill()
            drawSymbol("checkmark", .textBackgroundColor, size: 9, weight: .heavy, center: NSPoint(x: box.midX, y: box.midY), scale: scale)
        } else {
            let circle = NSBezierPath(ovalIn: box.insetBy(dx: 0.75, dy: 0.75))
            circle.lineWidth = 1.5
            Pen.quiet.withAlphaComponent(0.6).setStroke()
            circle.stroke()
        }
    }

    func animateTick(_ line: Int) {
        guard !Motion.isReduced, let lines = textStorage?.lines, lines.indices.contains(line) else { return }
        ticking = (lines[line].range.location, .now)
        Task { @MainActor [weak self] in
            while let self, let ticking, -ticking.since.timeIntervalSinceNow < 0.3 {
                needsDisplay = true
                try? await Task.sleep(for: .milliseconds(16))
            }
            self?.ticking = nil
            self?.needsDisplay = true
        }
    }

    /// A faint word where an empty paragraph has the caret, and in a document with nothing in it.
    private func drawPlaceholder() {
        guard isEditable, !hasMarkedText(), let storage = textStorage, storage.length > 0 else { return }
        let lines = storage.lines
        let isFocused = window?.firstResponder === self
        guard let index = isFocused ? lines.firstIndex(where: { NSLocationInRange(selectedRange().location, $0.range) }) : lines.count == 1 ? 0 : nil,
              lines[index].words.length == 0, lines[index].cell == nil else { return }
        let text: String? = switch lines[index].block.kind {
        case .paragraph: tr("Write, or type “/” for blocks")
        case .title: tr("Title")
        case .heading: tr("Heading")
        case .subheading: tr("Subheading")
        case .task: tr("New task")
        case .bullet, .numbered: tr("New line")
        case .quote: tr("Quote")
        case .divider, .table: nil
        }
        guard let text else { return }
        let place = place(lines[index])
        let style = storage.attribute(.paragraphStyle, at: lines[index].range.location, effectiveRange: nil) as? NSParagraphStyle
        (text as NSString).draw(at: NSPoint(x: column.minX + (style?.headIndent ?? 0), y: place.first - place.font.ascender),
                                withAttributes: [.font: place.font, .foregroundColor: NSColor.placeholderTextColor])
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    // MARK: Pointer

    private var tracking: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    private func isClickable(_ item: Item) -> Bool {
        switch item.kind {
        case .time: true
        case .check, .owner, .due, .handle, .addRow, .addColumn: isEditable
        default: false
        }
    }

    private func clickable(at point: CGPoint) -> Item? {
        items().last { isClickable($0) && $0.rect.insetBy(dx: -2, dy: -2).contains(point) }
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        hover(convert(event.locationInWindow, from: nil))
    }

    func hover(_ point: CGPoint?) {
        hovered = point
        needsDisplay = true
        guard let point, let item = clickable(at: point) else {
            toolTip = nil
            return
        }
        (item.kind == .handle ? NSCursor.openHand : .pointingHand).set()
        if case .time(let t) = item.kind { toolTip = tr("Play from \(clock(t))") } else { toolTip = nil }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        hover(nil)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        hovered = point
        controller?.closeSlash()
        if let item = clickable(at: point), let controller {
            switch item.kind {
            case .time(let t): controller.player?.play(from: t)
            case .check: controller.tick(item.line)
            case .owner: ownerMenu(item.line, at: item.rect)
            case .due: editDue(item.line, at: item.rect)
            case .handle: dragOrMenu(item, from: event)
            case .addRow: controller.edit(table: .rowBelow, at: item.line)
            case .addColumn: controller.edit(table: .columnAfter, at: item.line)
            default: break
            }
            return
        }
        isSelecting = true
        controller?.updateSelection()
        // Returns when the button is up again.
        super.mouseDown(with: event)
        isSelecting = false
        controller?.updateSelection()
    }

    /// A click on the handle opens its menu; a drag takes the block along.
    private func dragOrMenu(_ item: Item, from down: NSEvent) {
        guard let controller, let window else { return }
        let start = down.locationInWindow
        var dragged = false
        while let event = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if event.type == .leftMouseUp { break }
            if !dragged, hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) < 4 { continue }
            dragged = true
            NSCursor.closedHand.set()
            autoscroll(with: event)
            dropTarget = boundary(nearest: convert(event.locationInWindow, from: nil).y)
            needsDisplay = true
        }
        let target = dropTarget
        dropTarget = nil
        needsDisplay = true
        let lines = controller.lines
        guard lines.indices.contains(item.line) else { return }
        if !dragged {
            blockMenu(item.line).popUp(positioning: nil, at: NSPoint(x: item.rect.minX, y: item.rect.maxY + 4), in: self)
        } else if let target {
            controller.move(controller.unit(at: item.line, in: lines), before: target)
        }
    }

    /// The paragraph before which the place nearest to `y` is; tables are not entered.
    private func boundary(nearest y: CGFloat) -> Int {
        guard let controller, let storage = textStorage else { return 0 }
        let lines = storage.lines
        var best = (distance: CGFloat.greatestFiniteMagnitude, index: 0), i = 0
        while i < lines.count {
            let span = controller.unit(at: i, in: lines)
            let box = lines[i].cell != nil ? tableFrame(span, lines)?.bounds ?? lineRect(lines[i]) : lineRect(lines[i])
            if abs(box.minY - y) < best.distance { best = (abs(box.minY - y), i) }
            if abs(box.maxY - y) < best.distance { best = (abs(box.maxY - y), span.upperBound + 1) }
            i = span.upperBound + 1
        }
        return best.index
    }

    // MARK: Menus

    private func item(_ title: String, _ symbol: String? = nil, on: Bool = false, _ action: @escaping () -> Void) -> NSMenuItem {
        let item = ActionItem(title, action)
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        item.state = on ? .on : .off
        return item
    }

    private func submenu(_ title: String, _ symbol: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        item.submenu = NSMenu()
        items.forEach { item.submenu!.addItem($0) }
        return item
    }

    /// What can be done with a block, from its handle.
    func blockMenu(_ index: Int) -> NSMenu {
        let menu = NSMenu()
        guard let controller, controller.lines.indices.contains(index) else { return menu }
        let line = controller.lines[index], block = line.block
        if let t = block.t {
            menu.addItem(item(tr("Play from \(clock(t))"), "play") { controller.player?.play(from: t) })
            menu.addItem(.separator())
        }
        if line.cell == nil, block.kind != .divider {
            let choices = BlockChoice.allCases.filter { $0 != .table && $0 != .divider }
            menu.addItem(submenu(tr("Turn into"), "arrow.2.squarepath", choices.map { choice in
                item(choice.title, choice.symbol, on: choice.kind == block.kind) { [weak self] in
                    self?.setSelectedRange(NSRange(location: line.range.location, length: 0))
                    controller.turn(into: choice.kind)
                }
            }))
        }
        if block.kind == .task {
            menu.addItem(submenu(tr("Owner"), "person", ownerItems(index, at: lineRect(line))))
            menu.addItem(item(tr("Date…"), "calendar") { [weak self] in self.map { $0.editDue(index, at: $0.lineRect(line)) } })
        }
        for (title, symbol, step) in [(tr("Move up"), "arrow.up", -1), (tr("Move down"), "arrow.down", 1)] {
            menu.addItem(item(title, symbol) { [weak self] in
                self?.setSelectedRange(NSRange(location: line.range.location, length: 0))
                controller.move(step)
            })
        }
        menu.addItem(item(tr("Duplicate"), "plus.square.on.square") { controller.duplicate(unit: index) })
        menu.addItem(.separator())
        menu.addItem(item(tr("Delete"), "trash") { controller.delete(unit: index) })
        return menu
    }

    private func tableItems(_ index: Int) -> [NSMenuItem] {
        guard let controller else { return [] }
        func change(_ title: String, _ symbol: String, _ change: DocumentController.TableChange) -> NSMenuItem {
            item(title, symbol) { controller.edit(table: change, at: index) }
        }
        return [change(tr("Add row above"), "arrow.up.to.line", .rowAbove), change(tr("Add row below"), "arrow.down.to.line", .rowBelow),
                change(tr("Add column before"), "arrow.left.to.line", .columnBefore), change(tr("Add column after"), "arrow.right.to.line", .columnAfter),
                .separator(), change(tr("Delete row"), "minus.circle", .deleteRow), change(tr("Delete column"), "minus.circle", .deleteColumn),
                change(tr("Delete table"), "trash", .delete), .separator()]
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        let point = convert(event.locationInWindow, from: nil)
        guard let controller, let layoutManager, let textContainer else { return menu }
        let glyph = layoutManager.glyphIndex(for: NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y), in: textContainer)
        let lines = controller.lines, index = controller.line(at: layoutManager.characterIndexForGlyph(at: glyph), in: lines)
        guard lines.indices.contains(index) else { return menu }
        let block = lines[index].block
        var first: [NSMenuItem] = []
        if let t = block.t { first += [item(tr("Play from \(clock(t))"), "play") { controller.player?.play(from: t) }, .separator()] }
        if isEditable, lines[index].cell != nil { first += tableItems(index) }
        if isEditable, block.kind == .task {
            first += [submenu(tr("Owner"), "person", ownerItems(index, at: lineRect(lines[index]))),
                      item(tr("Date…"), "calendar") { [weak self] in self.map { $0.editDue(index, at: $0.lineRect(lines[index])) } }, .separator()]
        }
        for (at, item) in first.enumerated() { menu.insertItem(item, at: at) }
        return menu
    }

    private func ownerItems(_ index: Int, at rect: CGRect) -> [NSMenuItem] {
        guard let controller, controller.lines.indices.contains(index) else { return [] }
        let action = controller.lines[index].block.action
        func set(_ owner: String?) {
            var action = action
            action.owner = owner
            controller.set(action, at: index)
        }
        var items = controller.attendees.map { person in item(person.name, on: action.owner == person.name) { set(action.owner == person.name ? nil : person.name) } }
        if !items.isEmpty { items.append(.separator()) }
        items.append(item(tr("Somebody else…")) { [weak self] in
            self?.show(NameField(name: action.owner ?? "") { [weak self] name in
                set(name.isEmpty ? nil : name)
                self?.popover?.close()
            }, at: rect)
        })
        if action.owner != nil { items.append(item(tr("Nobody")) { set(nil) }) }
        return items
    }

    private func ownerMenu(_ index: Int, at rect: CGRect) {
        let menu = NSMenu()
        ownerItems(index, at: rect).forEach(menu.addItem)
        menu.popUp(positioning: nil, at: NSPoint(x: rect.minX, y: rect.maxY + 4), in: self)
    }

    private func editDue(_ index: Int, at rect: CGRect) {
        guard let controller, controller.lines.indices.contains(index) else { return }
        show(DueEditor(action: controller.lines[index].block.action, change: { controller.set($0, at: index) }, done: { [weak self] in self?.popover?.close() }), at: rect)
    }

    func editLink() {
        guard let controller, let window else { return }
        let selection = selectedRange()
        window.makeFirstResponder(self)
        show(NameField(name: controller.currentLink ?? "", prompt: tr("Link address")) { [weak self] address in
            self?.popover?.close()
            controller.setLink(address, on: selection)
        }, at: rect(of: selection.length > 0 ? selection : NSRange(location: selection.location, length: 0)))
    }

    private func show(_ view: some View, at rect: CGRect) {
        popover?.close()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: view)
        self.popover = popover
        popover.show(relativeTo: rect.width < 1 ? rect.insetBy(dx: -1, dy: 0) : rect, of: self, preferredEdge: .maxY)
    }

    // MARK: Keys

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, isEditable, let command = EditorCommand.of(event) {
            controller?.perform(command)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func becomeFirstResponder() -> Bool {
        let did = super.becomeFirstResponder()
        if did { controller?.focused(true) }
        needsDisplay = true
        return did
    }

    override func resignFirstResponder() -> Bool {
        let did = super.resignFirstResponder()
        if did { controller?.focused(false) }
        needsDisplay = true
        return did
    }

    override func viewWillMove(toWindow window: NSWindow?) {
        if window == nil {
            controller?.flush()
            popover?.close()
        }
        super.viewWillMove(toWindow: window)
    }

    /// The caret stays before the last line break, which ends the last paragraph.
    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        let last = max((textStorage?.length ?? 1) - 1, 0)
        let clamped = ranges.map { value -> NSValue in
            let range = value.rangeValue, start = min(range.location, last)
            return NSValue(range: NSRange(location: start, length: min(NSMaxRange(range), last) - start))
        }
        super.setSelectedRanges(clamped, affinity: affinity, stillSelecting: stillSelecting)
    }

    // MARK: Pasteboard

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { DocumentController.copyTypes }

    override func writeSelection(to board: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        board.declareTypes(types, owner: nil)
        return types.reduce(false) { writeSelection(to: board, type: $1) || $0 }
    }

    override func writeSelection(to board: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        controller?.write(type, to: board) ?? false
    }

    override func copy(_: Any?) {
        guard selectedRange().length > 0 else { return }
        _ = writeSelection(to: .general, types: DocumentController.copyTypes)
    }

    override func cut(_ sender: Any?) {
        guard isEditable, selectedRange().length > 0 else { return }
        copy(sender)
        delete(sender)
    }

    override func paste(_: Any?) {
        guard isEditable else { return }
        controller?.paste(.general)
    }

    override func pasteAsPlainText(_: Any?) {
        guard isEditable else { return }
        controller?.paste(.general, plain: true)
    }

    /// Text dropped here, also text dragged from another place of the same document.
    override func readSelection(from board: NSPasteboard) -> Bool { controller?.paste(board) ?? false }
    override func readSelection(from board: NSPasteboard, type _: NSPasteboard.PasteboardType) -> Bool { controller?.paste(board) ?? false }

    /// Files are for the window, which makes meetings of them.
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { isEditable ? [DocumentController.blocksType, .rtf, .html, .string] : [] }

    #if DEBUG
        /// For the tour: where to click the circle or the handle of a paragraph.
        func point(check: Bool, line: Int) -> CGPoint? {
            if !check, let lines = textStorage?.lines, lines.indices.contains(line) { hovered = CGPoint(x: column.midX, y: lineRect(lines[line]).midY) }
            return items().first { item in
                guard item.line == line else { return false }
                if case .check = item.kind { return check }
                return !check && item.kind == .handle
            }.map { CGPoint(x: $0.rect.midX, y: $0.rect.midY) }
        }
    #endif

    // MARK: VoiceOver

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        guard let controller else { return nil }
        let lines = controller.lines, index = controller.line(at: selectedRange().location, in: lines)
        guard lines.indices.contains(index) else { return nil }
        let block = lines[index].block
        var actions: [NSAccessibilityCustomAction] = []
        if let t = block.t {
            actions.append(NSAccessibilityCustomAction(name: tr("Play from \(clock(t))")) {
                controller.player?.play(from: t)
                return true
            })
        }
        if block.kind == .task, isEditable {
            actions.append(NSAccessibilityCustomAction(name: block.done ? tr("Not done") : tr("Done")) {
                controller.tick(index)
                return true
            })
        }
        return actions
    }
}

/// A menu item that does what it is given.
private final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    required init(coder _: NSCoder) { fatalError("not in a nib") }

    @objc private func fire() { run() }
}
