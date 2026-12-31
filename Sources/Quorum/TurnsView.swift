import AppKit
import QuorumCore
import SwiftUI

/// Every turn of the transcript in one view, which draws only the rows that are seen.
final class TurnsView: NSView {
    /// What is under a point.
    enum Hit: Equatable {
        case name(Int), chip(Int), more(Int), sentence(Lyrics.Place), row(Int), nothing

        var row: Int? {
            switch self {
            case .name(let i), .chip(let i), .more(let i), .row(let i): i
            case .sentence(let place): place.turn
            case .nothing: nil
            }
        }
    }

    weak var pane: TranscriptPane!
    private(set) var hovered = Hit.nothing
    private var pressed = Hit.nothing
    /// The row chosen with the keyboard.
    private(set) var selected: Int?
    private var elements: [TurnElement]?
    /// Names, times and initials made so far: every row that comes into sight has three of them.
    private var made: [Words: (line: CTLine, width: CGFloat)] = [:]
    private struct Words: Hashable { var text: String, font: ObjectIdentifier }
    private var nameFont = NSFont.preferredFont(forTextStyle: .callout), timeFont = NSFont.preferredFont(forTextStyle: .subheadline)
    private let initialFont = NSFont.systemFont(ofSize: 10, weight: .semibold)
    #if DEBUG
        /// For `LyricsTour`: how often it drew and how long that took.
        private(set) var draws = 0, drawTime = 0.0
    #endif

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        // Words and flat colours need no more than 8 bits a colour, and drawing them in the 16 a wide screen offers takes far longer.
        layer?.contentsFormat = .RGBA8Uint
        takeFonts()
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    required init?(coder _: NSCoder) { fatalError() }

    // MARK: Places

    /// The sizes of the system's text styles, asked for when the page changes and not for every row.
    private func takeFonts() {
        nameFont = .systemFont(ofSize: NSFont.preferredFont(forTextStyle: .callout).pointSize, weight: .semibold)
        timeFont = .monospacedDigitSystemFont(ofSize: NSFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .regular)
        made = [:]
    }

    private func width(_ text: String, _ font: NSFont) -> CGFloat {
        line(text, font).width
    }

    private func line(_ text: String, _ font: NSFont) -> (line: CTLine, width: CGFloat) {
        let key = Words(text: text, font: ObjectIdentifier(font))
        if let line = made[key] { return line }
        // The colour is that of the context, so that one line does for every state.
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font, .init(kCTForegroundColorFromContextAttributeName as String): true]))
        let new = (line: line, width: CGFloat(ceil(CTLineGetTypographicBounds(line, nil, nil, nil))))
        made[key] = new
        return new
    }

    /// Words on one line with their middle at a height.
    private func draw(_ line: CTLine, _ font: NSFont, _ color: NSColor, x: CGFloat, middle: CGFloat, _ context: CGContext) {
        context.setFillColor(color.cgColor)
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.textPosition = CGPoint(x: x, y: middle + (font.ascender + font.descender) / 2)
        CTLineDraw(line, context)
    }

    private func name(_ i: Int) -> (text: String, isGuess: Bool) {
        let meeting = pane.content!.cast.meeting, speaker = pane.layout_!.turns[i].speaker
        return (meeting.name(of: speaker), meeting.recognised.contains(speaker))
    }

    func nameRect(_ i: Int) -> CGRect {
        let (text, isGuess) = name(i)
        let width = min(self.width(text, nameFont) + (isGuess ? 20 : 0), pane.textWidth - 60)
        return CGRect(x: pane.textX, y: pane.rowTop(i) - 4, width: width, height: 24)
    }

    /// The time: after the name, or, where the same person goes on, at the left of the words while the pointer is on them.
    private func chipRect(_ i: Int) -> CGRect {
        let width = width(clock(pane.layout_!.turns[i].t0), timeFont)
        if pane.continues(i) { return CGRect(x: pane.textX - 4 - width - 8, y: pane.textTop(i) + (pane.lineHeight - 24) / 2, width: width + 8, height: 24) }
        // Room for the sign of playing, which the row under the pointer shows.
        return CGRect(x: nameRect(i).maxX + 2, y: pane.rowTop(i) - 4, width: width + 14 + (hovered.row == i ? 10 : 0), height: 24)
    }

    private func moreRect(_ i: Int) -> CGRect {
        CGRect(x: pane.column.maxX - 17, y: pane.rowTop(i) - (pane.continues(i) ? 1 : 4), width: 24, height: 24)
    }

    func hit(_ point: CGPoint) -> Hit {
        guard let layout = pane.layout_ else { return .nothing }
        let i = pane.row(at: point.y)
        guard pane.rows.indices.contains(i), pane.rowRect(i).contains(point) else { return .nothing }
        if !pane.continues(i), nameRect(i).contains(point) { return .name(i) }
        if chipRect(i).contains(point) { return .chip(i) }
        if moreRect(i).contains(point) { return .more(i) }
        if layout.turns[i].id != pane.editing,
           let at = layout.lines[i].index(at: CGPoint(x: point.x - pane.textX, y: point.y - pane.textTop(i)), lineHeight: pane.lineHeight),
           let sentence = layout.lyrics.sentences[i].firstIndex(where: { at < $0.utf16.upperBound }) {
            return .sentence(Lyrics.Place(turn: i, sentence: sentence))
        }
        return .row(i)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard pane?.layout_ != nil, let context = NSGraphicsContext.current?.cgContext else { return }
        #if DEBUG
            let began = CACurrentMediaTime()
            defer { (draws, drawTime) = (draws + 1, drawTime + CACurrentMediaTime() - began) }
        #endif
        var i = pane.row(at: dirtyRect.minY)
        while i < pane.rows.count, pane.rows[i].y < dirtyRect.maxY {
            if needsToDraw(pane.rowRect(i)) { draw(row: i, context, dirtyRect) }
            i += 1
        }
    }

    private func draw(row i: Int, _ context: CGContext, _ dirty: CGRect) {
        let content = pane.content!, layout = pane.layout_!, turn = layout.turns[i]
        let color = NSColor(Ink.of(turn.speaker)), frame = pane.rowRect(i)

        if selected == i, window?.firstResponder === self {
            NSColor.keyboardFocusIndicatorColor.setStroke()
            let ring = NSBezierPath(roundedRect: frame.insetBy(dx: 1.5, dy: 1.5), xRadius: Radius.chip, yRadius: Radius.chip)
            ring.lineWidth = 3
            ring.stroke()
        }

        // While it plays, the sentence being said is at full strength, the rest of its turn steps back and everything else further.
        let lit = turn.id == pane.editing ? [] : pane.lit.filter { $0.key.turn == i && $0.value > 0 }.map { (rects: pane.rects(of: $0.key), value: $0.value) }
        let strength = lit.map(\.value).max() ?? 0
        let step = pane.dim * (NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.4 : 1)
        // Under the pointer a row comes forward to be read.
        let back = 1 - step * (hovered.row == i ? 0.3 : 0.66 - 0.24 * strength)

        if turn.id != pane.editing {
            if case .sentence(let place) = hovered, place.turn == i, place != pane.now {
                wash(pane.rects(of: place), NSColor.labelColor.withAlphaComponent(0.05))
            }
            drawFound(i, content)

            if lit.isEmpty {
                drawText(i, context, dirty, strength: back)
            } else {
                let areas = lit.map { $0.rects.map { $0.insetBy(dx: -1.5, dy: 0) } }
                context.saveGState()
                context.addRect(frame)
                for rects in areas { context.addRects(rects) }
                context.clip(using: .evenOdd)
                drawText(i, context, dirty, strength: back)
                context.restoreGState()
                for (sentence, rects) in zip(lit, areas) {
                    context.saveGState()
                    context.clip(to: rects)
                    drawText(i, context, dirty, strength: back + (1 - back) * sentence.value, weight: sentence.value)
                    context.restoreGState()
                }
            }
        }

        if dirty.minY < pane.textTop(i) + 16 {
            context.saveGState()
            context.setAlpha(1 - step * 0.45 * (1 - strength))
            drawHeader(i, content, turn, color, context)
            context.restoreGState()
        }
    }

    private func wash(_ rects: [CGRect], _ color: NSColor) {
        let path = NSBezierPath()
        // One shape, so that where the lines of a sentence touch the colour is not laid twice.
        for rect in rects { path.appendRoundedRect(rect.insetBy(dx: -5, dy: -0.5), xRadius: 6, yRadius: 6) }
        color.setFill()
        path.fill()
    }

    /// Found places get a background and the one the search is at an underline as well, so it is not told by colour alone.
    private func drawFound(_ i: Int, _ content: TranscriptContent) {
        let turn = pane.layout_!.turns[i]
        // They come in the order of the turns.
        var low = 0, high = content.found.count
        while low < high {
            let middle = (low + high) / 2
            if content.found[middle].turn < turn.id { low = middle + 1 } else { high = middle }
        }
        while low < content.found.count, content.found[low].turn == turn.id {
            let found = content.found[low], isCurrent = found == content.current
            let rects = pane.layout_!.lines[i].rects(TranscriptPane.utf16(found.range, in: turn.text), lineHeight: pane.lineHeight)
            for rect in rects.map({ $0.offsetBy(dx: pane.textX, dy: pane.textTop(i)) }) {
                NSColor(Ink.theirs).withAlphaComponent(isCurrent ? 0.5 : 0.22).setFill()
                NSBezierPath(roundedRect: rect.insetBy(dx: -1, dy: 1), xRadius: 3, yRadius: 3).fill()
                if isCurrent {
                    NSColor.labelColor.setFill()
                    CGRect(x: rect.minX, y: rect.maxY - 2.5, width: rect.width, height: 1).fill()
                }
            }
            low += 1
        }
    }

    /// `weight` thickens the letters where they stand, so that lighting a sentence up never moves a word to another line.
    private func drawText(_ i: Int, _ context: CGContext, _ dirty: CGRect, strength: CGFloat, weight: CGFloat = 0) {
        let lines = pane.layout_!.lines[i].lines, height = pane.lineHeight, top = pane.textTop(i)
        let baseline = TranscriptPane.lineSpacing / 2 + pane.font.ascender
        let first = max(Int((dirty.minY - top) / height), 0), end = min(Int(((dirty.maxY - top) / height).rounded(.up)), lines.count)
        guard first < end else { return }
        context.saveGState()
        context.setAlpha((0.86 + 0.14 * weight) * strength)
        context.setFillColor(NSColor.textColor.cgColor)
        if weight > 0 {
            context.setStrokeColor(NSColor.textColor.cgColor)
            context.setLineWidth(0.55 * weight)
            context.setTextDrawingMode(.fillStroke)
        }
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        for line in first..<end {
            context.textPosition = CGPoint(x: pane.textX, y: top + CGFloat(line) * height + baseline)
            CTLineDraw(lines[line], context)
        }
        context.restoreGState()
    }

    private func drawHeader(_ i: Int, _ content: TranscriptContent, _ turn: Turn, _ color: NSColor, _ context: CGContext) {
        let isHovered = hovered.row == i, isFirst = !pane.continues(i)
        if isFirst { drawSpeaker(i, content.cast.meeting.name(of: turn.speaker), color, context) }

        if isFirst || isHovered {
            let chip = chipRect(i).insetBy(dx: 0, dy: 3), isLit = hovered == .chip(i), ink = isLit ? NSColor.labelColor : NSColor(Ink.quiet)
            if isLit || isHovered && isFirst {
                NSColor.labelColor.withAlphaComponent(isLit ? 0.12 : 0.06).setFill()
                NSBezierPath(roundedRect: chip, xRadius: chip.height / 2, yRadius: chip.height / 2).fill()
            }
            if isHovered, isFirst { symbol("play.fill", size: 7, ink, centre: CGPoint(x: chip.minX + 10, y: chip.midY)) }
            let time = line(clock(turn.t0), timeFont)
            draw(time.line, timeFont, ink, x: chip.maxX - (isFirst ? 7 : 4) - time.width, middle: chip.midY, context)
        }

        if isHovered || selected == i {
            let more = moreRect(i)
            if hovered == .more(i) {
                NSColor.labelColor.withAlphaComponent(0.08).setFill()
                NSBezierPath(ovalIn: more).fill()
            }
            symbol("ellipsis", size: 13, NSColor(Ink.quiet), centre: CGPoint(x: more.midX, y: more.midY))
        }
    }

    /// The avatar, like `Avatar`, and the name.
    private func drawSpeaker(_ i: Int, _ full: String, _ color: NSColor, _ context: CGContext) {
        let circle = CGRect(x: pane.rowX + Space.m, y: pane.rowTop(i), width: TranscriptPane.avatar, height: TranscriptPane.avatar)
        context.setFillColor(color.withAlphaComponent(0.16).cgColor)
        context.fillEllipse(in: circle)
        let initial = line(String(full.split(separator: " ").last?.first ?? "?").uppercased(), initialFont)
        draw(initial.line, initialFont, color, x: circle.midX - initial.width / 2, middle: circle.midY, context)

        let (_, isGuess) = name(i), nameRect = nameRect(i), room = nameRect.width - (isGuess ? 20 : 0), text = line(full, nameFont)
        let words = text.width <= room ? text.line : CTLineCreateTruncatedLine(text.line, room, .end, line("…", nameFont).line) ?? text.line
        draw(words, nameFont, color, x: nameRect.minX, middle: nameRect.midY, context)
        if hovered == .name(i) { context.fill(CGRect(x: nameRect.minX, y: nameRect.midY + nameFont.capHeight / 2 + 2, width: min(text.width, room), height: 1)) }
        if isGuess { symbol("person.wave.2.fill", size: 10, color, centre: CGPoint(x: nameRect.maxX - 8, y: nameRect.midY)) }
    }

    private func symbol(_ name: String, size: CGFloat, _ color: NSColor, centre: CGPoint) {
        let look = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold).applying(.init(paletteColors: [color]))
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(look) else { return }
        let size = image.size
        image.draw(in: CGRect(x: centre.x - size.width / 2, y: centre.y - size.height / 2, width: size.width, height: size.height),
                   from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    // MARK: Pointer

    private func hover(_ point: CGPoint?) {
        guard pane.layout_ != nil else { return }
        let new = point.map(hit) ?? .nothing
        guard new != hovered else { return }
        let old = hovered
        hovered = new
        for i in [old.row, new.row] { if let i, pane.rows.indices.contains(i) { setNeedsDisplay(pane.rowRect(i)) } }
        toolTip = tip(new)
    }

    private func tip(_ hit: Hit) -> String? {
        switch hit {
        case .name(let i): name(i).isGuess ? tr("Recognised by voice. Click if this is somebody else.") : tr("Name this speaker")
        case .chip(let i): tr("Play from \(clock(pane.layout_!.turns[i].t0))")
        case .more: tr("More")
        default: nil
        }
    }

    /// The page moved under a pointer that did not.
    func hoverAgain() {
        guard let window, window.isKeyWindow else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        hover(visibleRect.contains(point) ? point : nil)
    }

    private func setCursor() {
        switch hovered {
        case .name, .chip, .more: NSCursor.pointingHand.set()
        default: NSCursor.arrow.set()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        hover(convert(event.locationInWindow, from: nil))
        // Not over the field of the turn being edited, which has a pointer of its own.
        if pane.editor?.frame.contains(convert(event.locationInWindow, from: nil)) != true { setCursor() }
    }

    override func mouseExited(with _: NSEvent) { hover(nil) }

    override func mouseDown(with event: NSEvent) {
        // Takes the keyboard from a field, which keeps what was typed.
        window?.makeFirstResponder(self)
        choose(nil)
        pressed = hit(convert(event.locationInWindow, from: nil))
        switch pressed {
        case .more(let i):
            pane.menu(for: i)?.popUp(positioning: nil, at: CGPoint(x: moreRect(i).minX, y: moreRect(i).maxY), in: self)
            pressed = .nothing
        case .sentence(let place) where event.clickCount == 2:
            pane.beginEditing(place.turn)
            pressed = .nothing
        default: break
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressed = .nothing }
        guard pressed == hit(convert(event.locationInWindow, from: nil)) else { return }
        switch pressed {
        case .name(let i): pane.nameSpeaker(i)
        case .chip(let i): pane.playTurn(i)
        case .sentence(let place): pane.play(place)
        default: break
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        hit(convert(event.locationInWindow, from: nil)).row.flatMap(pane.menu)
    }

    // MARK: Keyboard

    override var acceptsFirstResponder: Bool { true }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return true
    }

    private func choose(_ i: Int?) {
        for row in [selected, i] { if let row, pane.rows.indices.contains(row) { setNeedsDisplay(pane.rowRect(row)) } }
        selected = i
    }

    /// Up and down choose a turn, Return edits it, with Option it plays from there, with Control it shows its menu.
    override func keyDown(with event: NSEvent) {
        let count = pane.rows.count
        guard count > 0, let keys = event.charactersIgnoringModifiers?.unicodeScalars.first else { return super.keyDown(with: event) }
        let chosen = selected.flatMap { $0 < count ? $0 : nil }
        switch Int(keys.value) {
        case NSUpArrowFunctionKey, NSDownArrowFunctionKey:
            let step = Int(keys.value) == NSUpArrowFunctionKey ? -1 : 1
            let i = chosen.map { min(max($0 + step, 0), count - 1) } ?? pane.now?.turn ?? min(pane.row(at: visibleRect.midY), count - 1)
            choose(i)
            pane.scroll(toShow: i)
            NSAccessibility.post(element: accessibilityTurns()[i], notification: .focusedUIElementChanged)
        case NSCarriageReturnCharacter, NSEnterCharacter:
            guard let chosen else { return super.keyDown(with: event) }
            if event.modifierFlags.contains(.option) { pane.playTurn(chosen) }
            else if event.modifierFlags.contains(.control) { showMenu(chosen) }
            else { pane.beginEditing(chosen) }
        case 0x1B: choose(nil)
        case 0x20: pane.content?.cast.model.player.toggle()
        case NSPageUpFunctionKey: pane.scroll(toMiddle: visibleRect.midY - visibleRect.height * 0.8)
        case NSPageDownFunctionKey: pane.scroll(toMiddle: visibleRect.midY + visibleRect.height * 0.8)
        case NSHomeFunctionKey: pane.scroll(toMiddle: 0)
        case NSEndFunctionKey: pane.scroll(toMiddle: bounds.height)
        default: super.keyDown(with: event)
        }
    }

    @objc func copy(_: Any?) {
        if let selected { pane.copyText(selected) }
    }

    func showMenu(_ i: Int) {
        guard pane.rows.indices.contains(i) else { return }
        pane.menu(for: i)?.popUp(positioning: nil, at: CGPoint(x: moreRect(i).minX, y: moreRect(i).maxY), in: self)
    }

    // MARK: VoiceOver

    /// Called when the words, the names or the text size changed.
    func forgetElements() {
        takeFonts()
        elements = nil
        hovered = .nothing
        if let selected, selected >= pane.rows.count { self.selected = nil }
    }

    private func accessibilityTurns() -> [TurnElement] {
        if let elements { return elements }
        let made = (pane.layout_?.turns ?? []).indices.map { TurnElement(self, $0) }
        elements = made
        return made
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .list }
    override func accessibilityLabel() -> String? { tr("Transcript") }
    override func accessibilityChildren() -> [Any]? { subviews.filter { !$0.isHidden } + accessibilityTurns() as [Any] }

    fileprivate func describe(_ i: Int) -> String {
        guard let turn = pane.layout_?.turns[i], let meeting = pane.content?.cast.meeting else { return "" }
        let guess = meeting.recognised.contains(turn.speaker) ? ", " + tr("Recognised by voice") : ""
        return "\(meeting.name(of: turn.speaker))\(guess), \(clock(turn.t0)). \(turn.text)"
    }
}

/// One turn for VoiceOver: its words and who said them; pressing it plays from there.
private final class TurnElement: NSAccessibilityElement {
    private weak var view: TurnsView?
    private let row: Int

    init(_ view: TurnsView, _ row: Int) {
        self.view = view
        self.row = row
        super.init()
    }

    private func onMain<T: Sendable>(_ work: @MainActor (TurnsView) -> T, _ gone: T) -> T {
        let view = view
        return MainActor.assumeIsolated { view.map(work) ?? gone }
    }

    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityParent() -> Any? { view }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityLabel() -> String? { onMain({ [row] in $0.describe(row) }, "") }

    override func accessibilityFrame() -> NSRect {
        onMain({ [row] view in
            guard row < view.pane.rows.count, let window = view.window else { return .zero }
            return window.convertToScreen(view.convert(view.pane.rowRect(row), to: nil))
        }, .zero)
    }

    override func accessibilityPerformPress() -> Bool {
        onMain({ [row] in
            $0.pane.playTurn(row)
            return true
        }, false)
    }

    override func accessibilityPerformShowMenu() -> Bool {
        onMain({ [row] in
            $0.showMenu(row)
            return true
        }, false)
    }

    override func accessibilityCustomActions() -> [NSAccessibilityCustomAction]? {
        let view = view, row = row
        return [
            NSAccessibilityCustomAction(name: tr("Edit")) {
                MainActor.assumeIsolated { view?.pane.beginEditing(row) }
                return true
            },
            NSAccessibilityCustomAction(name: tr("Name this speaker")) {
                MainActor.assumeIsolated { view?.pane.nameSpeaker(row) }
                return true
            },
        ]
    }
}
