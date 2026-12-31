import AppKit
import QuorumCore
import SwiftUI

/// Notes as they are typed. In the file a moment is a line `[12:34] ★ words`; here the time is a small tag beside the words, amber with a
/// star where the moment was marked, and a click on it plays the recording from there. The words of all lines stand on one edge.
struct NotesText: NSViewRepresentable {
    @Binding var text: String
    /// The cursor goes to the end whenever this changes.
    let jumps: Int
    /// Scrolls inside; otherwise it says its height.
    let scrolls: Bool
    let play: ((Double) -> Void)?
    @Binding var height: CGFloat

    func makeCoordinator() -> Coordinator { Coordinator(jumps: jumps) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = NotesTextView.make()
        view.delegate = context.coordinator
        let scroll = scrolls ? NSScrollView() : PassingScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = scrolls
        scroll.autohidesScrollers = true
        scroll.documentView = view
        context.coordinator.view = view
        return scroll
    }

    func updateNSView(_: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.changed = { text = $0 }
        coordinator.play = play
        coordinator.view?.measured = scrolls ? nil : { new in if abs(new - height) > 0.5 { height = new } }
        coordinator.show(text)
        if coordinator.jumps != jumps {
            coordinator.jumps = jumps
            // After this pass, when the line that was added stands in the text.
            Task { @MainActor in coordinator.view?.jumpToEnd() }
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        weak var view: NotesTextView?
        var changed: (String) -> Void = { _ in }
        var play: ((Double) -> Void)?
        var jumps: Int
        private var shown: String?

        init(jumps: Int) { self.jumps = jumps }

        /// Only what came from elsewhere is set; what was typed here is there already.
        func show(_ text: String) {
            guard text != shown, let view else { return }
            shown = text
            view.show(text)
        }

        func textDidChange(_: Notification) {
            guard let view else { return }
            view.arrange()
            let text = view.plain(NSRange(location: 0, length: view.textStorage?.length ?? 0))
            shown = text
            changed(text)
        }

        func textViewDidChangeSelection(_: Notification) { view?.typingAttributes = NotesTextView.base }

        func textView(_: NSTextView, clickedOn cell: NSTextAttachmentCellProtocol, in _: NSRect, at _: Int) {
            guard let cell = cell as? MomentCell, let t = seconds(ofClock: cell.moment.clock) else { return }
            play?(max(t - 3, 0))
        }
    }
}

/// Lets the page around it scroll.
private final class PassingScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
}

/// The time of a line, one character of the text: the arrows go past it and Backspace takes it away.
private final class MomentCell: NSTextAttachmentCell {
    let moment: Moments.Stamp
    /// From the edge to the words, the same for every line.
    var column: CGFloat = 0
    static let height: CGFloat = 18
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)

    init(_ moment: Moments.Stamp) {
        self.moment = moment
        super.init(textCell: "")
        setAccessibilityLabel(moment.isStarred ? tr("Marked at \(moment.clock)") : moment.clock)
    }

    @available(*, unavailable) required init(coder _: NSCoder) { fatalError() }

    /// Wide enough for the star, so that tags with and without it are the same.
    static func width(of clock: String) -> CGFloat { ceil((clock as NSString).size(withAttributes: [.font: font]).width) + 28 }

    override func cellSize() -> NSSize { NSSize(width: column, height: Self.height) }
    override func cellBaselineOffset() -> NSPoint { NSPoint(x: 0, y: -4.5) }
    override func wantsToTrackMouse() -> Bool { true }

    override func draw(withFrame frame: NSRect, in _: NSView?) {
        let tag = NSRect(x: frame.minX, y: frame.minY, width: column - Space.m, height: Self.height)
        let ink = moment.isStarred ? NSColor(Ink.warning) : NSColor(Ink.quiet)
        ink.withAlphaComponent(moment.isStarred ? 0.15 : 0.09).setFill()
        NSBezierPath(roundedRect: tag, xRadius: Self.height / 2, yRadius: Self.height / 2).fill()
        let words = moment.clock as NSString, look: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: ink], size = words.size(withAttributes: look)
        var left = tag.midX - size.width / 2
        if moment.isStarred, let star = NSImage(systemSymbolName: "star.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 8.5, weight: .regular).applying(.init(paletteColors: [NSColor(Ink.theirs)]))) {
            left = tag.midX - (star.size.width + 3 + size.width) / 2
            star.draw(in: NSRect(x: left, y: tag.midY - star.size.height / 2, width: star.size.width, height: star.size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            left += star.size.width + 3
        }
        words.draw(at: NSPoint(x: left, y: tag.midY - size.height / 2), withAttributes: look)
    }
}

final class NotesTextView: NSTextView {
    var measured: ((CGFloat) -> Void)? { didSet { measure() } }
    fileprivate static var base: [NSAttributedString.Key: Any] { [.font: Fonts.reading, .foregroundColor: NSColor.labelColor] }

    fileprivate static func make() -> NotesTextView {
        // TextKit 1, whose cells take clicks.
        let storage = NSTextStorage(), layout = NSLayoutManager(), container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        let view = NotesTextView(frame: .zero, textContainer: container)
        view.autoresizingMask = [.width]
        view.isVerticallyResizable = true
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.textContainerInset = .zero
        view.drawsBackground = false
        view.importsGraphics = false
        view.allowsUndo = true
        view.insertionPointColor = NSColor(Ink.mine)
        view.selectedTextAttributes = [.backgroundColor: Pen.selection]
        view.setAccessibilityLabel(tr("Notes"))
        return view
    }

    // MARK: Text and file

    fileprivate func show(_ text: String) {
        guard let storage = textStorage else { return }
        let place = selectedRange(), wasAtEnd = place.location == storage.length
        storage.setAttributedString(Self.styled(text))
        arrange()
        let end = storage.length
        setSelectedRange(NSRange(location: wasAtEnd ? end : min(place.location, end), length: 0))
        undoManager?.removeAllActions(withTarget: storage)
    }

    private static func styled(_ text: String) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for (i, line) in text.components(separatedBy: "\n").enumerated() {
            if i > 0 { out.append(NSAttributedString(string: "\n", attributes: base)) }
            guard let moment = Moments.stamp(of: line) else {
                out.append(NSAttributedString(string: line, attributes: base))
                continue
            }
            let tag = NSTextAttachment()
            tag.attachmentCell = MomentCell(moment)
            let mark = NSMutableAttributedString(attachment: tag)
            mark.addAttributes(base, range: NSRange(location: 0, length: mark.length))
            out.append(mark)
            out.append(NSAttributedString(string: moment.words, attributes: base))
        }
        return out
    }

    /// The text as it is kept, with the times written out.
    fileprivate func plain(_ range: NSRange) -> String {
        guard let storage = textStorage else { return "" }
        var out = ""
        storage.enumerateAttribute(.attachment, in: range) { value, part, _ in
            if let cell = (value as? NSTextAttachment)?.attachmentCell as? MomentCell { out += cell.moment.prefix } else { out += storage.attributedSubstring(from: part).string }
        }
        return out
    }

    // MARK: Look

    /// Every line on the same edge: that of the words beside the widest tag, or the page's while there is no tag.
    fileprivate func arrange() {
        guard let storage = textStorage else { return }
        let all = NSRange(location: 0, length: storage.length)
        var cells: [MomentCell] = []
        storage.enumerateAttribute(.attachment, in: all) { value, _, _ in if let cell = (value as? NSTextAttachment)?.attachmentCell as? MomentCell { cells.append(cell) } }
        let column = cells.map { MomentCell.width(of: $0.moment.clock) + Space.m }.max() ?? 0, isMoved = cells.contains { $0.column != column }
        cells.forEach { $0.column = column }
        let string = storage.string as NSString
        storage.beginEditing()
        var at = 0
        while at < string.length {
            let line = string.paragraphRange(for: NSRange(location: at, length: 0))
            let isTimed = storage.attribute(.attachment, at: line.location, effectiveRange: nil) != nil
            storage.addAttribute(.paragraphStyle, value: Self.paragraph(first: isTimed ? 0 : column, column), range: line)
            at = NSMaxRange(line)
        }
        storage.endEditing()
        defaultParagraphStyle = Self.paragraph(first: column, column)
        if isMoved { layoutManager?.invalidateLayout(forCharacterRange: all, actualCharacterRange: nil) }
        typingAttributes = Self.base
        measure()
    }

    private static func paragraph(first: CGFloat, _ column: CGFloat) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        (style.firstLineHeadIndent, style.headIndent) = (first, column)
        (style.lineSpacing, style.paragraphSpacing, style.minimumLineHeight) = (3, 5, MomentCell.height)
        return style
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        measure()
    }

    private func measure() {
        guard let measured, let layoutManager, let textContainer, frame.width > 0 else { return }
        layoutManager.ensureLayout(for: textContainer)
        let height = ceil(layoutManager.usedRect(for: textContainer).maxY)
        // Not in the middle of the layout that asked.
        Task { @MainActor in measured(height) }
    }

    fileprivate func jumpToEnd() {
        window?.makeFirstResponder(self)
        let end = NSRange(location: textStorage?.length ?? 0, length: 0)
        setSelectedRange(end)
        scrollRangeToVisible(end)
    }

    // MARK: Copy and paste, as the file has it

    override func writeSelection(to board: NSPasteboard, types _: [NSPasteboard.PasteboardType]) -> Bool {
        board.clearContents()
        return board.setString(plain(selectedRange()), forType: .string)
    }

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    override func paste(_: Any?) {
        guard let text = NSPasteboard.general.string(forType: .string) else { return }
        let new = Self.styled(text.replacingOccurrences(of: "\r\n", with: "\n")), range = selectedRange()
        guard shouldChangeText(in: range, replacementString: new.string) else { return }
        textStorage?.replaceCharacters(in: range, with: new)
        didChangeText()
        setSelectedRange(NSRange(location: range.location + new.length, length: 0))
    }
}
