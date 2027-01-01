import AppKit
import QuorumCore
import SwiftUI

/// The text of the minutes. What is not words (bullets, numbers, circles, symbols, cards, times, owners, days) it draws beside
/// them and answers clicks on; none of it is part of the text.
final class EditorTextView: NSTextView {
    weak var controller: DocumentController?
    /// Room left of the text for the '+' and the handle.
    var gutter: CGFloat = 0
    /// While the mouse selects, the bar over the selection waits.
    private(set) var isSelecting = false
    private var storageKept: NSTextStorage?
    private var hovered: CGPoint?
    private var popover: NSPopover?
    /// Where a dragged block would go: before this paragraph.
    private var dropTarget: Int?
    /// A faded picture of what is dragged, under the pointer.
    private var ghost: (image: NSImage, frame: CGRect)?
    private var ticking: (location: Int, since: Date)?
    /// The block whose '+' and handle show, and since when, to fade them in.
    private var gutterBlock: (location: Int, since: Date)?
    /// Draws again and again until what fades or grows has arrived.
    private var animation: Task<Void, Never>?
    private var animatesUntil = Date.distantPast
    private var lastWidth: CGFloat = 0
    /// Only while somebody writes: red lines under names and mixed languages are in the way of reading. Switched off in the Edit menu, it stays off.
    private static var checksSpelling = true

    static let top: CGFloat = 12
    /// Both targets of the gutter, side by side.
    static let gutter: CGFloat = 40
    private static let target: CGFloat = 24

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
        view.isContinuousSpellCheckingEnabled = false
        // Three hyphens make a divider.
        view.isAutomaticDashSubstitutionEnabled = false
        view.linkTextAttributes = [.foregroundColor: Pen.link, .underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: Pen.underline,
                                   .cursor: NSCursor.pointingHand]
        view.selectedTextAttributes = [.backgroundColor: Pen.selection]
        view.insertionPointColor = .labelColor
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

    /// How much of the foot of what is visible lies under the player.
    var covered: CGFloat { max(enclosingScrollView?.contentInsets.bottom ?? 0, 92) }

    /// No caret while blocks are chosen.
    func showCaret(_ shows: Bool) {
        insertionPointColor = shows ? .labelColor : .clear
        updateInsertionPointStateAndRestartTimer(shows)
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
        /// Over the space before the paragraph.
        var top: CGFloat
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
        return Place(top: first.minY + origin.y, first: baseline, last: lastBaseline, bottom: lastBaseline - font.descender, end: last.maxY + origin.y, firstMaxX: used.maxX + origin.x, font: font)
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

    /// Around a block: its lines, or a table whole.
    private func frame(of span: ClosedRange<Int>, _ lines: [Line]) -> CGRect {
        if lines[span.lowerBound].cell != nil, let table = tableFrame(span, lines) { return table.bounds }
        let place = place(lines[span.lowerBound])
        let top = place.first - place.font.ascender
        return CGRect(x: column.minX, y: top, width: column.width, height: foot(lines[span.lowerBound], place) - top)
    }

    /// Under the words of a paragraph, and under the tags of a task.
    private func foot(_ line: Line, _ place: Place) -> CGFloat { place.bottom + (Measure.hasChips(line.block) ? Measure.chips : 0) }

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
        case picked, table(header: CGFloat, rows: [CGFloat], columns: [CGFloat]), bullet(Int), number(Int), check(done: Bool), progress(done: Int, of: Int),
             quote, divider, section(Output.Part), time(Double), owner(String?), due(String?, overdue: Bool), plus, handle, addRow, addColumn, drop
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
        var out: [Item] = []
        let selection = window?.firstResponder === self ? selectedRange() : NSRange(location: NSNotFound, length: 0)
        let chosen = controller.chosen(lines)

        /// The '+' and the handle beside the block under the pointer.
        func gutterItems(_ line: Int, middle: CGFloat) {
            let size = Self.target, y = middle - size / 2
            // They share a few points, which are the handle's, so that neither leaves a narrow page.
            out.append(Item(kind: .plus, rect: CGRect(x: column.minX - gutter, y: y, width: size, height: size), line: line))
            out.append(Item(kind: .handle, rect: CGRect(x: column.minX - 20, y: y, width: size, height: size), line: line))
        }

        var i = 0
        while i < lines.count {
            let line = lines[i], block = line.block
            if line.cell != nil {
                let span = controller.unit(at: i, in: lines)
                if let table = tableFrame(span, lines) {
                    if chosen?.contains(i) == true { out.append(Item(kind: .picked, rect: table.bounds.insetBy(dx: -4, dy: -3), line: i)) }
                    out.append(Item(kind: .table(header: table.rows.first?.upperBound ?? table.bounds.minY, rows: table.rows.dropFirst().map(\.lowerBound),
                                                 columns: table.columns.dropFirst().map(\.lowerBound)), rect: table.bounds, line: i))
                    if isEditable, let hovered, table.bounds.insetBy(dx: -gutter, dy: -20).contains(hovered) {
                        gutterItems(i, middle: table.bounds.minY + Self.target / 2 + 2)
                        out.append(Item(kind: .addColumn, rect: CGRect(x: table.bounds.maxX + 4, y: table.bounds.minY, width: 16, height: table.bounds.height), line: span.upperBound))
                        out.append(Item(kind: .addRow, rect: CGRect(x: table.bounds.minX, y: table.bounds.maxY + 3, width: table.bounds.width, height: 14), line: span.upperBound))
                    }
                }
                i = span.upperBound + 1
                continue
            }
            let place = place(line)
            let style = storage.attribute(.paragraphStyle, at: line.range.location, effectiveRange: nil) as? NSParagraphStyle
            let textX = column.minX + (style?.headIndent ?? 0)
            let right = column.maxX

            if chosen?.contains(i) == true {
                let top = place.first - place.font.ascender
                out.append(Item(kind: .picked, rect: CGRect(x: column.minX - 4, y: top - 3, width: column.width + 8, height: foot(line, place) - top + 6), line: i))
            }

            switch block.kind {
            case .bullet: out.append(Item(kind: .bullet(block.indent), rect: CGRect(x: textX - 15, y: place.middle - 4, width: 8, height: 8), line: i))
            case .numbered: out.append(Item(kind: .number(numbers[i]), rect: CGRect(x: textX - 36, y: place.first, width: 30, height: 0), line: i))
            case .task:
                out.append(Item(kind: .check(done: block.done), rect: CGRect(x: textX - Measure.listStep - 4.5, y: place.middle - 12, width: 24, height: 24), line: i))
                let overdue = !block.done && block.dueDate.map { $0 < Self.today } == true
                let edge = right - (block.t == nil ? 0 : Measure.time)
                let owner = (kind: Kind.owner(block.owner), width: Measure.chip(block.owner ?? tr("Owner")), isThere: block.owner != nil)
                let due = (kind: Kind.due(block.due, overdue: overdue), width: Measure.chip(block.due ?? tr("Date")), isThere: block.due != nil)
                let near = isEditable && (hovered.map { $0.y >= place.top && $0.y < place.end } == true || NSLocationInRange(selection.location, line.range))
                // What the task has stands under its words, and what it lacks is offered after that. A task with neither offers both on its
                // own line, where that leaves room, so that nothing moves under the pointer.
                let isBelow = Measure.hasChips(block), width = owner.width + due.width + 4
                guard isBelow || near && place.firstMaxX + Space.m < edge - width else { break }
                var x = isBelow ? textX : edge - width
                for tag in owner.isThere || !due.isThere ? [owner, due] : [due, owner] where tag.isThere || near {
                    out.append(Item(kind: tag.kind, rect: CGRect(x: x, y: isBelow ? place.bottom + 3 : place.middle - 12, width: tag.width, height: 24), line: i))
                    x += tag.width + 4
                }
            case .quote:
                out.append(Item(kind: .quote, rect: CGRect(x: textX - 13, y: place.first - place.font.ascender, width: 2.5, height: place.bottom - place.first + place.font.ascender), line: i))
            case .divider:
                out.append(Item(kind: .divider, rect: CGRect(x: column.minX, y: place.middle, width: column.width, height: 1), line: i))
            case .heading:
                guard let part = block.part else { break }
                out.append(Item(kind: .section(part), rect: CGRect(x: column.minX - 1, y: place.middle - 9, width: 18, height: 18), line: i))
                guard part == .actions else { break }
                var done = 0, total = 0
                for other in lines[(i + 1)...] {
                    if other.block.kind == .title || other.block.kind == .heading { break }
                    if other.block.kind == .task, other.cell == nil, other.words.length > 0 {
                        total += 1
                        if other.block.done { done += 1 }
                    }
                }
                if total > 0 { out.append(Item(kind: .progress(done: done, of: total), rect: CGRect(x: right - 60, y: place.middle - 9, width: 60, height: 18), line: i)) }
            default: break
            }
            if let t = block.t {
                let width = Measure.beside(clock(t))
                out.append(Item(kind: .time(t), rect: CGRect(x: right - width, y: place.middle - 12, width: width, height: 24), line: i))
            }
            if isEditable, let hovered, hovered.y >= place.top, hovered.y < place.end { gutterItems(i, middle: place.middle) }
            i += 1
        }
        if let dropTarget {
            let y = dropTarget < lines.count ? frame(of: controller.unit(at: dropTarget, in: lines), lines).minY - 5
                : frame(of: controller.unit(at: lines.count - 1, in: lines), lines).maxY + 5
            out.append(Item(kind: .drop, rect: CGRect(x: column.minX, y: y - 1, width: column.width, height: 2), line: dropTarget))
        }
        return out
    }

    private static var today: String { Date.now.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day().dateSeparator(.dash)) }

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
        ghost?.image.draw(in: ghost!.frame, from: .zero, operation: .sourceOver, fraction: 0.4, respectFlipped: true, hints: nil)
    }

    private func drawUnder(_ item: Item) {
        let rect = item.rect
        switch item.kind {
        case .picked:
            Pen.chosen.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
        case .table(let header, let rows, let columns):
            let shape = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
            NSGraphicsContext.saveGraphicsState()
            shape.addClip()
            Pen.wash.setFill()
            NSRect(x: rect.minX, y: rect.minY, width: rect.width, height: header - rect.minY).fill(using: .sourceOver)
            Pen.hairline.setFill()
            for y in rows { NSRect(x: rect.minX, y: y.rounded() - 0.5, width: rect.width, height: 1).fill(using: .sourceOver) }
            for x in columns { NSRect(x: x.rounded() - 0.5, y: rect.minY, width: 1, height: rect.height).fill(using: .sourceOver) }
            NSGraphicsContext.restoreGraphicsState()
            Pen.hairline.setStroke()
            shape.stroke()
        case .quote:
            NSColor.labelColor.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 1.5, yRadius: 1.5).fill()
        case .divider:
            Pen.hairline.setFill()
            rect.fill(using: .sourceOver)
        default: break
        }
    }

    private func drawOver(_ item: Item) {
        let rect = item.rect, isHovered = hovered.map(rect.contains) == true
        switch item.kind {
        case .bullet(let level):
            let dot = NSBezierPath(ovalIn: rect.insetBy(dx: 1.25, dy: 1.25))
            Pen.quiet.set()
            if level % 3 == 1 { dot.lineWidth = 1.2; dot.stroke() } else if level % 3 == 2 { NSBezierPath(rect: rect.insetBy(dx: 1.75, dy: 1.75)).fill() } else { dot.fill() }
        case .number(let number):
            let font = NSFont.monospacedDigitSystemFont(ofSize: Fonts.reading.pointSize, weight: .regular)
            let text = "\(number)." as NSString, size = text.size(withAttributes: [.font: font])
            text.draw(at: NSPoint(x: rect.maxX - size.width, y: rect.minY - font.ascender), withAttributes: [.font: font, .foregroundColor: NSColor.labelColor])
        case .check(let done):
            drawCheck(done, in: rect.insetBy(dx: 4.5, dy: 4.5), at: item.line)
        case .section(let part):
            let (symbol, color): (String, Color) = switch part {
            case .summary: ("text.alignleft", Ink.mine)
            case .decisions: ("checkmark.seal.fill", Ink.done)
            case .actions: ("checklist", Ink.mine)
            case .topics: ("text.bubble.fill", Ink.of(Speaker.remote(2)))
            case .questions: ("questionmark.circle.fill", Ink.theirs)
            case .notes, .transcript: ("square.and.pencil", Ink.quiet)
            }
            // The sign in a filled shape is white; one colour alone would hide it.
            drawSymbol(symbol, NSColor(color), size: 14, weight: .semibold, center: NSPoint(x: rect.midX, y: rect.midY), inside: part == .decisions || part == .questions ? .white : nil)
        case .progress(let done, let total):
            label("\(done)/\(total)", Pen.quiet, in: rect)
        case .time(let t):
            let shape = NSBezierPath(roundedRect: rect.insetBy(dx: 0, dy: 2.5), xRadius: 9.5, yRadius: 9.5)
            (isHovered ? Pen.chosen : Pen.chip).setFill()
            shape.fill()
            if isHovered {
                drawSymbol("play.fill", .labelColor, size: 8, weight: .regular, center: NSPoint(x: rect.minX - 7, y: rect.midY))
            }
            label(clock(t), isHovered ? .labelColor : Pen.quiet, in: rect)
        case .owner(let name):
            // In the colour they speak in, where they are one of the speakers.
            let speaker = controller?.attendees.first { $0.name == name }?.speaker
            chip(name ?? tr("Owner"), "person.fill", name == nil ? nil : speaker.map { NSColor(Ink.of($0)) } ?? Pen.quiet, isHovered, in: rect)
        case .due(let due, let overdue):
            chip(due ?? tr("Date"), "calendar", due == nil ? nil : overdue ? Pen.warning : Pen.quiet, isHovered, in: rect)
        case .plus, .handle:
            let alpha = gutterAlpha
            if isHovered { pill(rect.insetBy(dx: 1, dy: 1), Pen.hover) }
            let color = Pen.quiet.withAlphaComponent(0.75 * alpha)
            if item.kind == .plus {
                drawSymbol("plus", color, size: 11, weight: .medium, center: NSPoint(x: rect.midX, y: rect.midY))
            } else {
                color.setFill()
                for column in 0..<2 {
                    for row in 0..<3 { NSBezierPath(ovalIn: NSRect(x: rect.midX - 3.25 + CGFloat(column) * 4, y: rect.midY - 5.25 + CGFloat(row) * 4, width: 2.5, height: 2.5)).fill() }
                }
            }
        case .addRow, .addColumn:
            pill(rect, isHovered ? Pen.chosen : Pen.wash)
            drawSymbol("plus", isHovered ? .labelColor : Pen.quiet, size: 9, weight: .bold, center: NSPoint(x: rect.midX, y: rect.midY))
        case .drop:
            Pen.quiet.withAlphaComponent(0.6).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 1, yRadius: 1).fill()
        default: break
        }
    }

    private func pill(_ rect: CGRect, _ color: NSColor) {
        color.setFill()
        NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5).fill()
    }

    /// Quiet words beside a line, at the right of their place.
    private func label(_ text: String, _ color: NSColor, in rect: CGRect) {
        let style = NSMutableParagraphStyle()
        style.alignment = .right
        style.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [.font: Fonts.beside, .foregroundColor: color, .paragraphStyle: style]
        let height = (text as NSString).size(withAttributes: attributes).height
        (text as NSString).draw(in: NSRect(x: rect.minX, y: rect.midY - height / 2, width: rect.width - 6, height: height), withAttributes: attributes)
    }

    /// A tag under a task, on a breath of its own colour. Without a colour it is one that could be filled in.
    private func chip(_ text: String, _ symbol: String, _ color: NSColor?, _ isHovered: Bool, in rect: CGRect) {
        let ink = color ?? .placeholderTextColor
        // Read here, where the look of the page is the current one.
        let ground = color?.usingColorSpace(.sRGB)?.withAlphaComponent(isHovered && isEditable ? 0.2 : 0.1) ?? (isHovered ? Pen.chip : .clear)
        ground.setFill()
        NSBezierPath(roundedRect: rect.insetBy(dx: 0, dy: 2), xRadius: 10, yRadius: 10).fill()
        drawSymbol(symbol, ink, size: 9, weight: .medium, center: NSPoint(x: rect.minX + 13, y: rect.midY))
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [.font: Fonts.beside, .foregroundColor: ink, .paragraphStyle: style]
        let height = (text as NSString).size(withAttributes: attributes).height
        (text as NSString).draw(in: NSRect(x: rect.minX + 21, y: rect.midY - height / 2, width: rect.width - 28, height: height), withAttributes: attributes)
    }

    private func drawSymbol(_ name: String, _ color: NSColor, size: CGFloat, weight: NSFont.Weight, center: NSPoint, scale: CGFloat = 1, inside: NSColor? = nil) {
        let configuration = NSImage.SymbolConfiguration(pointSize: size * scale, weight: weight).applying(.init(paletteColors: [inside, color].compactMap(\.self)))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else { return }
        image.draw(in: NSRect(x: center.x - image.size.width / 2, y: center.y - image.size.height / 2, width: image.size.width, height: image.size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    private var gutterAlpha: CGFloat {
        guard !Motion.isReduced, let gutterBlock else { return 1 }
        return min(CGFloat(-gutterBlock.since.timeIntervalSinceNow) / 0.12, 1)
    }

    private func animate(for seconds: Double) {
        animatesUntil = max(animatesUntil, .now + seconds)
        guard animation == nil else { return }
        animation = Task { @MainActor [weak self] in
            while let self, animatesUntil > .now {
                needsDisplay = true
                try? await Task.sleep(for: .milliseconds(16))
            }
            self?.animation = nil
            self?.needsDisplay = true
        }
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
            Pen.fill.setFill()
            NSBezierPath(ovalIn: box).fill()
            drawSymbol("checkmark", .white, size: 8, weight: .bold, center: NSPoint(x: box.midX, y: box.midY), scale: scale)
        } else {
            let circle = NSBezierPath(ovalIn: box.insetBy(dx: 0.5, dy: 0.5))
            circle.lineWidth = 1.2
            Pen.quiet.setStroke()
            circle.stroke()
        }
    }

    func animateTick(_ line: Int) {
        guard !Motion.isReduced, let lines = textStorage?.lines, lines.indices.contains(line) else { return }
        ticking = (lines[line].range.location, .now)
        animate(for: 0.3)
    }

    /// A faint word where an empty paragraph has the caret, and in a document with nothing in it.
    private func drawPlaceholder() {
        guard isEditable, !hasMarkedText(), controller?.picked == nil, let storage = textStorage, storage.length > 0 else { return }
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
        case .check, .owner, .due, .plus, .handle, .addRow, .addColumn: isEditable
        default: false
        }
    }

    private func clickable(at point: CGPoint) -> Item? {
        items().last { isClickable($0) && $0.rect.contains(point) }
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        // Over the card the pointer is the card's.
        if controller?.linkCard?.frame.contains(point) != true { super.mouseMoved(with: event) }
        hover(point)
    }

    /// The character under the pointer, when it is on one.
    private func character(at point: CGPoint) -> Int? {
        guard let layoutManager, let textContainer, layoutManager.numberOfGlyphs > 0 else { return nil }
        let inside = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        let glyph = layoutManager.glyphIndex(for: inside, in: textContainer)
        guard layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer).contains(inside) else { return nil }
        return layoutManager.characterIndexForGlyph(at: glyph)
    }

    func hover(_ point: CGPoint?) {
        hovered = point
        needsDisplay = true
        guard let point else {
            toolTip = nil
            gutterBlock = nil
            controller?.leaveLinkCard()
            return
        }
        controller?.hoverLink(at: character(at: point), point: point)
        let items = items()
        if let handle = items.last(where: { $0.kind == .handle }), let location = textStorage?.lines[handle.line].range.location {
            if gutterBlock?.location != location {
                gutterBlock = (location, .now)
                if !Motion.isReduced { animate(for: 0.12) }
            }
        } else {
            gutterBlock = nil
        }
        guard let item = items.last(where: { isClickable($0) && $0.rect.contains(point) }) else {
            toolTip = nil
            return
        }
        (item.kind == .handle ? NSCursor.openHand : .pointingHand).set()
        toolTip = switch item.kind {
        case .time(let t): tr("Play from \(clock(t))")
        case .plus: tr("Click to add below, ⌥-click to add above")
        case .handle: tr("Drag to move, click for more")
        default: nil
        }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        hover(nil)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        hovered = point
        controller?.closeSlash()
        controller?.hideLinkCard()
        controller?.closeLinkField()
        if let item = clickable(at: point), let controller {
            if item.kind != .handle { controller.unpick() }
            switch item.kind {
            case .time(let t): controller.player?.play(from: t)
            case .check: controller.tick(item.line)
            case .owner: ownerMenu(item.line, at: item.rect)
            case .due: editDue(item.line, at: item.rect)
            case .plus: controller.addBlock(at: item.line, above: event.modifierFlags.contains(.option))
            case .handle: dragOrMenu(item, from: event)
            case .addRow: controller.edit(table: .rowBelow, at: item.line)
            case .addColumn: controller.edit(table: .columnAfter, at: item.line)
            default: break
            }
            return
        }
        // A click in the text leaves the chosen blocks.
        controller?.unpick()
        isSelecting = true
        controller?.updateSelection()
        // Returns when the button is up again.
        super.mouseDown(with: event)
        isSelecting = false
        controller?.updateSelection()
    }

    /// A click on the handle chooses the block and opens its menu; a drag takes it along, with the other chosen ones when it is one.
    private func dragOrMenu(_ item: Item, from down: NSEvent) {
        guard let controller, let window else { return }
        window.makeFirstResponder(self)
        let lines = controller.lines
        guard lines.indices.contains(item.line) else { return }
        let start = convert(down.locationInWindow, from: nil), unit = controller.unit(at: item.line, in: lines)
        let span = controller.chosen.flatMap { $0.contains(item.line) ? $0 : nil } ?? unit
        var dragged = false
        while let event = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if event.type == .leftMouseUp { break }
            let point = convert(event.locationInWindow, from: nil)
            if !dragged {
                guard hypot(point.x - start.x, point.y - start.y) >= 4 else { continue }
                dragged = true
                let frame = frame(of: controller.unit(at: span.lowerBound, in: lines), lines)
                    .union(self.frame(of: controller.unit(at: span.upperBound, in: lines), lines)).insetBy(dx: -4, dy: -3)
                ghost = picture(of: frame).map { ($0, frame) }
            }
            NSCursor.closedHand.set()
            autoscroll(with: event)
            let now = convert(event.locationInWindow, from: nil)
            ghost?.frame.origin.y = now.y - 8
            dropTarget = boundary(nearest: now.y)
            needsDisplay = true
        }
        let target = dropTarget
        (dropTarget, ghost) = (nil, nil)
        needsDisplay = true
        if !dragged {
            if controller.chosen?.contains(item.line) != true { controller.pick(item.line) }
            popUp(blockMenu(item.line), at: NSPoint(x: item.rect.minX, y: item.rect.maxY + 4))
        } else if let target {
            controller.move(span, before: target)
        }
    }

    /// What a part of the view shows now.
    private func picture(of rect: CGRect) -> NSImage? {
        guard let bitmap = bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        cacheDisplay(in: rect, to: bitmap)
        let image = NSImage(size: rect.size)
        image.addRepresentation(bitmap)
        return image
    }

    #if DEBUG
        /// The tour takes the menu instead of showing it over whatever the user is doing.
        var takeMenu: ((NSMenu) -> Void)?
    #endif

    private func popUp(_ menu: NSMenu, at point: NSPoint) {
        #if DEBUG
            if let takeMenu { return takeMenu(menu) }
        #endif
        menu.popUp(positioning: nil, at: point, in: self)
    }

    /// The paragraph before which the place nearest to `y` is; tables are not entered.
    private func boundary(nearest y: CGFloat) -> Int {
        guard let controller, let storage = textStorage else { return 0 }
        let lines = storage.lines
        var best = (distance: CGFloat.greatestFiniteMagnitude, index: 0), i = 0
        while i < lines.count {
            let span = controller.unit(at: i, in: lines)
            let box = frame(of: span, lines)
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

    /// What can be done with the chosen blocks, from the handle of one.
    func blockMenu(_ index: Int) -> NSMenu {
        let menu = NSMenu()
        guard let controller, controller.lines.indices.contains(index) else { return menu }
        let lines = controller.lines, line = lines[index], block = line.block
        let chosen = controller.chosen ?? controller.unit(at: index, in: lines), alone = chosen == controller.unit(at: index, in: lines)
        if alone, let t = block.t {
            menu.addItem(item(tr("Play from \(clock(t))"), "play") { controller.player?.play(from: t) })
            menu.addItem(.separator())
        }
        if chosen.contains(where: { lines[$0].cell == nil && lines[$0].block.kind != .divider }) {
            menu.addItem(submenu(tr("Turn into"), "arrow.2.squarepath", BlockChoice.texts.map { choice in
                item(choice.title, choice.symbol, on: alone && choice.kind == block.kind) { controller.turn(into: choice.kind) }
            }))
        }
        let duplicate = item(tr("Duplicate"), "plus.square.on.square") { controller.duplicate() }
        duplicate.keyEquivalent = "d"
        menu.addItem(duplicate)
        menu.addItem(item(tr("Move up"), "arrow.up") { controller.move(-1) })
        menu.addItem(item(tr("Move down"), "arrow.down") { controller.move(1) })
        menu.addItem(item(tr("Delete"), "trash") { controller.deletePicked() })
        if alone, block.kind == .task {
            menu.addItem(.separator())
            menu.addItem(submenu(tr("Owner"), "person", ownerItems(index, at: lineRect(line))))
            menu.addItem(item(tr("Date…"), "calendar") { [weak self] in self?.editDue(index) })
        }
        if alone, line.cell != nil {
            menu.addItem(.separator())
            // Rows and columns beside the caret's cell, else at the end.
            let caret = controller.line(at: selectedRange().location, in: lines)
            tableItems(chosen.contains(caret) && caret != chosen.lowerBound ? caret : chosen.upperBound).dropLast().forEach(menu.addItem)
        }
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
                      item(tr("Date…"), "calendar") { [weak self] in self?.editDue(index) }, .separator()]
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
        popUp(menu, at: NSPoint(x: rect.minX, y: rect.maxY + 4))
    }

    /// New minutes may have come while the menu was open. `rect` is nil for the whole line.
    private func editDue(_ index: Int, at rect: CGRect? = nil) {
        guard let controller, case let lines = controller.lines, lines.indices.contains(index) else { return }
        show(DueEditor(action: lines[index].block.action, change: { controller.set($0, at: index) }, done: { [weak self] in self?.popover?.close() }), at: rect ?? lineRect(lines[index]))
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
        guard window?.firstResponder === self, isEditable, let controller else { return super.performKeyEquivalent(with: event) }
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let typed = event.charactersIgnoringModifiers?.lowercased()
        if controller.picked != nil {
            // ⌘⇧ with an arrow moves chosen blocks, like ⌃⌘.
            if [125, 126].contains(event.keyCode), modifiers == [.command, .shift] {
                controller.move(event.keyCode == 126 ? -1 : 1)
                return true
            }
            if modifiers == .command {
                switch typed {
                case "c": copy(nil); return true
                case "x": cut(nil); return true
                case "v": paste(nil); return true
                default: break
                }
            }
        }
        if modifiers == .command, typed == "a" {
            selectAll(nil)
            return true
        }
        if let command = EditorCommand.of(event) {
            controller.perform(command)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    /// While blocks are chosen, the keys act on them and type nothing.
    override func keyDown(with event: NSEvent) {
        guard let controller, controller.picked != nil, !event.modifierFlags.contains(.command) else { return super.keyDown(with: event) }
        let shift = event.modifierFlags.contains(.shift)
        switch event.keyCode {
        case 126: controller.step(-1, extend: shift)
        case 125: controller.step(1, extend: shift)
        case 36, 76: controller.enterPicked()
        case 51, 117: controller.deletePicked()
        case 48: controller.indent(shift ? -1 : 1)
        case 53: controller.unpick()
        default: break
        }
    }

    override func selectAll(_ sender: Any?) {
        guard isEditable, let controller else { return super.selectAll(sender) }
        controller.selectAll()
    }

    override func delete(_ sender: Any?) {
        if controller?.picked != nil { controller?.deletePicked() } else { super.delete(sender) }
    }

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if controller?.picked != nil, [#selector(copy(_:)), #selector(cut(_:)), #selector(delete(_:))].contains(item.action) { return true }
        return super.validateUserInterfaceItem(item)
    }

    override func becomeFirstResponder() -> Bool {
        let did = super.becomeFirstResponder()
        if did {
            isContinuousSpellCheckingEnabled = isEditable && Self.checksSpelling
            controller?.focused(true)
        }
        needsDisplay = true
        return did
    }

    override func resignFirstResponder() -> Bool {
        let did = super.resignFirstResponder()
        if did {
            if isEditable { Self.checksSpelling = isContinuousSpellCheckingEnabled }
            isContinuousSpellCheckingEnabled = false
            controller?.focused(false)
        }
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
        guard let controller, controller.picked != nil || selectedRange().length > 0 else { return }
        _ = writeSelection(to: controller.pasteboard, types: DocumentController.copyTypes)
    }

    override func cut(_ sender: Any?) {
        guard isEditable, controller?.picked != nil || selectedRange().length > 0 else { return }
        copy(sender)
        delete(sender)
    }

    override func paste(_: Any?) {
        guard isEditable, let controller else { return }
        controller.paste(controller.pasteboard)
    }

    override func pasteAsPlainText(_: Any?) {
        guard isEditable, let controller else { return }
        controller.paste(controller.pasteboard, plain: true)
    }

    /// Text dropped here, also text dragged from another place of the same document.
    override func readSelection(from board: NSPasteboard) -> Bool { controller?.paste(board) ?? false }
    override func readSelection(from board: NSPasteboard, type _: NSPasteboard.PasteboardType) -> Bool { controller?.paste(board) ?? false }

    /// Files are for the window, which makes meetings of them.
    override var acceptableDragTypes: [NSPasteboard.PasteboardType] { isEditable ? [DocumentController.blocksType, .rtf, .html, .string] : [] }

    #if DEBUG
        enum Part { case check, plus, handle, owner, time }

        /// For the tour: the middle of what belongs to a paragraph, with the pointer over its line.
        func point(_ part: Part, line: Int) -> CGPoint? {
            if let lines = textStorage?.lines, lines.indices.contains(line) { hovered = CGPoint(x: column.midX, y: lineRect(lines[line]).midY) }
            return items().first { item in
                guard item.line == line else { return false }
                return switch item.kind {
                case .check: part == .check
                case .plus: part == .plus
                case .handle: part == .handle
                case .owner: part == .owner
                case .time: part == .time
                default: false
                }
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
