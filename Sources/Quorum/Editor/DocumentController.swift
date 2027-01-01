import AppKit
import QuorumCore
import SwiftUI

/// Somebody who was in the meeting: a name to give a task to, in the colour that speaker has everywhere.
struct Attendee: Equatable {
    var name: String
    var speaker: String
}

/// A block the '/' menu and the Format menu offer.
enum BlockChoice: CaseIterable, Identifiable {
    case body, title, heading, subheading, checklist, bulleted, numbered, quote, divider, table

    var id: Self { self }

    var title: String {
        switch self {
        case .body: tr("Text")
        case .title: tr("Title")
        case .heading: tr("Heading")
        case .subheading: tr("Subheading")
        case .checklist: tr("Checklist")
        case .bulleted: tr("Bulleted list")
        case .numbered: tr("Numbered list")
        case .quote: tr("Quote")
        case .divider: tr("Divider")
        case .table: tr("Table")
        }
    }

    var symbol: String {
        switch self {
        case .body: "text.alignleft"
        case .title: "textformat.size.larger"
        case .heading: "textformat.size"
        case .subheading: "textformat"
        case .checklist: "checklist"
        case .bulleted: "list.bullet"
        case .numbered: "list.number"
        case .quote: "text.quote"
        case .divider: "minus"
        case .table: "tablecells"
        }
    }

    var kind: Minutes.Block.Kind {
        switch self {
        case .body: .paragraph
        case .title: .title
        case .heading: .heading
        case .subheading: .subheading
        case .checklist: .task
        case .bulleted: .bullet
        case .numbered: .numbered
        case .quote: .quote
        case .divider: .divider
        case .table: .table
        }
    }

    /// What typing at the start of a line does the same.
    var markdown: String {
        switch self {
        case .title: "#"
        case .heading: "##"
        case .subheading: "###"
        case .checklist: "[]"
        case .bulleted: "-"
        case .numbered: "1."
        case .quote: ">"
        case .divider: "---"
        case .body, .table: ""
        }
    }

    /// Words typed after '/' that find it, besides its own name: the English ones work in every language.
    var words: String {
        let more = switch self {
        case .body: "text"
        case .checklist: "todo"
        case .title: "h1"
        case .heading: "h2"
        case .subheading: "h3"
        default: ""
        }
        return "\(title) \(kind.rawValue) \(more)"
    }

    /// The blocks that hold words, which a line can be turned into.
    static var texts: [BlockChoice] { allCases.filter { $0 != .table && $0 != .divider } }
}

/// What can be done to the text by key, by menu and by button.
enum EditorCommand: CaseIterable {
    case title, heading, subheading, body, checklist, bulleted, numbered, table, bold, italic, underline, strikethrough, code, highlight, link, tick,
         duplicate, moveUp, moveDown, find, pastePlain

    var name: String {
        switch self {
        case .title: tr("Title")
        case .heading: tr("Heading")
        case .subheading: tr("Subheading")
        case .body: tr("Text")
        case .checklist: tr("Checklist")
        case .bulleted: tr("Bulleted list")
        case .numbered: tr("Numbered list")
        case .table: tr("Table")
        case .bold: tr("Bold")
        case .italic: tr("Italic")
        case .underline: tr("Underline")
        case .strikethrough: tr("Strikethrough")
        case .code: tr("Inline code")
        case .highlight: tr("Highlight")
        case .link: tr("Add link…")
        case .tick: tr("Tick the task")
        case .duplicate: tr("Duplicate")
        case .moveUp: tr("Move up")
        case .moveDown: tr("Move down")
        case .find: tr("Find in the minutes…")
        case .pastePlain: tr("Paste and match style")
        }
    }

    /// The key with the modifiers, as Notes has them.
    var shortcut: (key: Character, modifiers: NSEvent.ModifierFlags)? {
        switch self {
        case .title: ("t", [.command, .shift])
        case .heading: ("h", [.command, .shift])
        case .subheading: ("j", [.command, .shift])
        case .body: ("b", [.command, .shift])
        case .checklist: ("l", [.command, .shift])
        case .bulleted: ("7", [.command, .shift])
        case .numbered: ("9", [.command, .shift])
        case .table: ("t", [.command, .option])
        case .bold: ("b", .command)
        case .italic: ("i", .command)
        case .underline: ("u", .command)
        case .code: ("e", .command)
        case .link: ("k", .command)
        case .duplicate: ("d", .command)
        case .tick: ("u", [.command, .shift])
        case .moveUp: (Character(UnicodeScalar(NSUpArrowFunctionKey)!), [.command, .control])
        case .moveDown: (Character(UnicodeScalar(NSDownArrowFunctionKey)!), [.command, .control])
        case .find: ("f", [.command, .option])
        case .pastePlain: ("v", [.command, .option, .shift])
        case .strikethrough, .highlight: nil
        }
    }

    /// ⌥⌘0 to ⌥⌘6, as in Notion, by the place of the digit keys.
    private static let levels: [UInt16: EditorCommand] = [29: .body, 18: .title, 19: .heading, 20: .subheading, 21: .checklist, 23: .bulleted, 22: .numbered]

    /// The command a key press asks for. ⇧⌘8 is the third of the list keys and makes a checklist too.
    static func of(_ event: NSEvent) -> EditorCommand? {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard modifiers.contains(.command) else { return nil }
        if modifiers == [.command, .option], let command = levels[event.keyCode] { return command }
        // With Shift a digit key types a sign, so digits are known by their place.
        let digits: [UInt16: Character] = [26: "7", 28: "8", 25: "9"]
        let typed = digits[event.keyCode] ?? event.charactersIgnoringModifiers?.lowercased().first
        if modifiers == [.command, .shift], typed == "8" { return .checklist }
        return allCases.first { $0.shortcut.map { $0.key == typed && $0.modifiers == modifiers } == true }
    }
}

/// The '/' menu while it is open.
struct SlashMenuState: Equatable {
    struct Item: Hashable {
        var choice: BlockChoice
        /// Changes the line it was typed on, instead of putting a new block there.
        var turns: Bool
    }

    /// Where the '/' stands.
    var start: Int
    var query = ""
    var selected = 0
    /// The line has words of its own, which can be turned into something else.
    var hasText = false
    /// Put there by the '+' of the gutter, so that Esc takes it away again.
    var added = false
    /// Around the '/', in the view's own coordinates.
    var line: CGRect = .zero
    /// Under the line, else above it.
    var below = true
    /// The most the menu may be high without leaving what is visible.
    var room: CGFloat = 400

    static let row: CGFloat = 32, header: CGFloat = 24, edge: CGFloat = 6

    var basic: [Item] { matching(BlockChoice.allCases).map { Item(choice: $0, turns: false) } }
    var turns: [Item] { hasText ? matching(BlockChoice.texts).map { Item(choice: $0, turns: true) } : [] }
    var items: [Item] { basic + turns }

    /// As high as everything in it, or as the room there is.
    var height: CGFloat {
        let sections = [basic, turns].filter { !$0.isEmpty }
        let all = sections.reduce(2 * Self.edge) { $0 + Self.header + CGFloat($1.count) * (Self.row + 1) }
        return min(all, room)
    }

    private func matching(_ choices: [BlockChoice]) -> [BlockChoice] {
        // Words without tone marks find the names that have them.
        let find = Finder(query)
        return find.isEmpty ? choices : choices.filter { !find.ranges(in: $0.words).isEmpty }
    }
}

/// The bar over the selected words: it stands where the selection began, so that growing it moves nothing.
struct SelectionBarState: Equatable {
    var anchor: Int
    var below: Bool
    /// Where the anchor's line begins on it, and where the bar's middle goes.
    var x: CGFloat
    var y: CGFloat
}

/// The card under a link the pointer rests on.
struct LinkCardState: Equatable {
    var range: NSRange
    var address: String
    var frame: CGRect
}

/// The field at the selection where a link is typed.
struct LinkFieldState: Equatable {
    var range: NSRange
    var address: String
    /// The linked words, when they can be changed too.
    var text: String?
    var origin: CGPoint
}

/// The document of the minutes while it is open: what the user does to it, and when it is saved.
@MainActor @Observable
final class DocumentController: NSObject {
    // What the views around the text show.
    private(set) var height: CGFloat = 60
    private(set) var isFocused = false
    private(set) var slash: SlashMenuState?
    private(set) var bar: SelectionBarState?
    private(set) var linkCard: LinkCardState?
    private(set) var linkField: LinkFieldState?
    private(set) var activeStyle: RichText.Style = []
    private(set) var activeKind: Minutes.Block.Kind?

    @ObservationIgnored weak var view: EditorTextView?
    @ObservationIgnored var attendees: [Attendee] = []
    @ObservationIgnored var player: Player?
    /// Where copy, cut and paste go.
    @ObservationIgnored var pasteboard = NSPasteboard.general

    /// Blocks chosen as blocks, after Esc or from the handle: the line the arrows move, and the one they started at.
    private(set) var picked: (anchor: Int, head: Int)?
    /// The link under the pointer, on its way to a card, and the card on its way out.
    @ObservationIgnored private var resting: (range: NSRange, task: Task<Void, Never>)?
    @ObservationIgnored private var leaving: Task<Void, Never>?

    /// Which version of which minutes the text is.
    @ObservationIgnored private var key = ""
    @ObservationIgnored private var save: ([Minutes.Block]) -> Void = { _ in }
    /// As last saved or loaded.
    @ObservationIgnored private var saved: [Minutes.Block] = []
    /// As last given from outside.
    @ObservationIgnored private var incoming: [Minutes.Block] = []
    @ObservationIgnored private var isDirty = false
    @ObservationIgnored private var dirtySince: Date?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var quit: NSObjectProtocol?
    /// The text's own, so that another version can forget it and nothing else.
    @ObservationIgnored private let history = UndoManager()
    @ObservationIgnored private var tables: [UUID: NSTextTable] = [:]
    /// Set while the controller changes the text itself, which then is not checked again.
    @ObservationIgnored private var isEditing = false
    /// What the last change typed.
    @ObservationIgnored private var typed = ""

    override init() {
        super.init()
    }

    private var storage: NSTextStorage { view!.textStorage! }
    var lines: [Line] { view?.textStorage?.lines ?? [] }
    var document: [Minutes.Block] { view?.textStorage?.document ?? saved }

    // MARK: Loading and saving

    /// Shows a view's text; it is loaded with what was there last.
    func attach(_ view: EditorTextView) {
        self.view = view
        view.controller = self
        view.delegate = self
        // Delivered at once, in the thread that posts.
        quit = quit ?? NotificationCenter.default.addObserver(forName: .quorumSaves, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.flush() }
        }
        load(saved)
    }

    func detach(_ view: EditorTextView) {
        guard self.view === view else { return }
        flush()
        self.view = nil
        quit.map(NotificationCenter.default.removeObserver)
        quit = nil
        (slash, bar, picked, linkField, isFocused) = (nil, nil, nil, nil, false)
        hideLinkCard()
    }

    /// What the meeting holds now. Its own echo changes nothing; another version replaces the text.
    func take(_ blocks: [Minutes.Block], key: String, save: @escaping ([Minutes.Block]) -> Void) {
        if key != self.key {
            // Not saved from inside the view update that asks for the other version.
            if let (old, pending) = takeChanges() { Task { old(pending) } }
            (self.key, self.save, incoming, saved) = (key, save, blocks, blocks)
            load(blocks)
            return
        }
        guard blocks != incoming, blocks != saved else {
            self.save = save
            return
        }
        let old = incoming
        incoming = blocks
        if isDirty || view?.hasMarkedText() == true {
            // What is being typed stays; ticks set elsewhere come along. Other words from elsewhere are not written over: the text is
            // still saved against the one it started from, which keeps both.
            if blocks.unticked == old.unticked { self.save = save }
            takeTicks(blocks, since: old)
        } else {
            self.save = save
            saved = blocks
            load(blocks)
        }
    }

    private func takeTicks(_ theirs: [Minutes.Block], since old: [Minutes.Block]) {
        func ticks(_ blocks: [Minutes.Block]) -> [String: Bool] {
            Dictionary(blocks.filter { $0.kind == .task }.map { ($0.text.plain, $0.done) }) { a, _ in a }
        }
        let new = ticks(theirs), before = ticks(old)
        for (i, line) in lines.enumerated().reversed() where line.block.kind == .task {
            let text = storage.rich(line.words).plain
            if let done = new[text], done != before[text], done != line.block.done { change([i]) { $0.done = done } }
        }
    }

    private func load(_ blocks: [Minutes.Block]) {
        guard let view else { return }
        let selection = view.selectedRange()
        tables = [:]
        isEditing = true
        let text = complete(blocks)
        storage.setAttributedString(text)
        render()
        history.removeAllActions()
        view.setSelectedRange(NSRange(location: min(selection.location, max(storage.length - 1, 0)), length: 0))
        isEditing = false
        isDirty = false
        dirtySince = nil
        saved = storage.document
        (slash, bar, picked, linkField) = (nil, nil, nil, nil)
        hideLinkCard()
        view.showCaret(true)
        updateTyping()
        view.changed()
    }

    /// The paragraphs of a whole document: there is always one, and a place to write after a table or a divider at the end.
    private func complete(_ blocks: [Minutes.Block]) -> NSMutableAttributedString {
        var blocks = blocks
        if blocks.last.map({ $0.kind == .table || $0.kind == .divider }) ?? true { blocks.append(.init()) }
        return paragraphs(blocks)
    }

    private func changedByUser() {
        isDirty = true
        let since = dirtySince ?? .now
        dirtySince = since
        pending?.cancel()
        // At a pause, and every few seconds when there is none.
        let wait = min(0.5, max(3 - Date.now.timeIntervalSince(since), 0))
        pending = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            if !Task.isCancelled { self?.flush() }
        }
    }

    func flush() {
        if let (save, blocks) = takeChanges() { save(blocks) }
    }

    /// What has to be saved, and where to; nil when nothing changed.
    private func takeChanges() -> (([Minutes.Block]) -> Void, [Minutes.Block])? {
        pending?.cancel()
        guard isDirty, view != nil else { return nil }
        isDirty = false
        dirtySince = nil
        let blocks = storage.document
        guard blocks != saved else { return nil }
        saved = blocks
        return (save, blocks)
    }

    // MARK: Looks

    /// Sets the paragraphs whose look no longer fits what they are and where they stand.
    private func render() {
        let storage = storage
        var inSummary = false, afterTable = false
        storage.beginEditing()
        for line in storage.lines {
            var setting = Setting()
            if let cell = line.cell {
                if let table = tables[cell.table] {
                    setting.table = table
                } else {
                    let table = NSTextTable()
                    table.numberOfColumns = cell.columns
                    table.setContentWidth(100, type: .percentageValueType)
                    table.hidesEmptyCells = false
                    tables[cell.table] = table
                    setting.table = table
                }
            } else {
                if line.block.kind == .title || line.block.kind == .heading { inSummary = line.block.part == .summary }
                setting.inSummary = inSummary && line.block.kind != .table
                setting.afterTable = afterTable
            }
            afterTable = line.cell != nil
            let wanted = SetAs(line.box, setting)
            var range = NSRange()
            let current = storage.attribute(.setAs, at: line.range.location, longestEffectiveRange: &range, in: line.range) as? SetAs
            if current == wanted, range == line.range { continue }
            var runs: [(NSRange, RichText.Style, String?)] = []
            storage.enumerateAttributes(in: line.range) { attributes, range, _ in
                let isBreak = NSMaxRange(range) == NSMaxRange(line.range) && range.length == 1
                runs.append((range, isBreak ? [] : RichText.Style(rawValue: attributes[.inlineStyle] as? Int ?? 0), isBreak ? nil : attributes[.linkTarget] as? String))
            }
            for (range, style, link) in runs {
                var attributes = look(line.box, setting, style: style, link: link)
                attributes[.setAs] = wanted
                storage.setAttributes(attributes, range: range)
            }
        }
        storage.endEditing()
    }

    /// What typed characters get: the paragraph's block, and the styles of the words before them.
    private func updateTyping() {
        guard let view, !view.hasMarkedText(), storage.length > 0 else { return }
        let selection = view.selectedRange()
        let at = min(selection.location, storage.length - 1)
        let range = (storage.string as NSString).paragraphRange(for: NSRange(location: at, length: 0))
        let box = storage.attribute(.block, at: range.location, effectiveRange: nil) as? BlockBox ?? BlockBox(.init())
        let setting = (storage.attribute(.setAs, at: range.location, effectiveRange: nil) as? SetAs)?.setting ?? Setting()
        let words = NSRange(location: range.location, length: range.length - 1)
        let from = at > words.location ? at - 1 : words.length > 0 ? words.location : nil
        let style = RichText.Style(rawValue: from.flatMap { storage.attribute(.inlineStyle, at: $0, effectiveRange: nil) as? Int } ?? 0)
        // A link does not grow when something is typed at its end.
        var link: String?
        if at > words.location, at < NSMaxRange(words), let before = storage.attribute(.linkTarget, at: at - 1, effectiveRange: nil) as? String,
           before == storage.attribute(.linkTarget, at: at, effectiveRange: nil) as? String {
            link = before
        }
        var attributes = look(box, setting, style: style, link: link)
        attributes[.setAs] = SetAs(box, setting)
        view.typingAttributes = attributes
        let shown = selection.length > 0 ? RichText.Style(rawValue: storage.attribute(.inlineStyle, at: at, effectiveRange: nil) as? Int ?? 0) : style
        if activeStyle != shown { activeStyle = shown }
        let kind: Minutes.Block.Kind? = box.cell != nil ? .table : box.block.kind
        if activeKind != kind { activeKind = kind }
    }

    func heightChanged(_ new: CGFloat) {
        guard abs(new - height) > 0.5 else { return }
        // Not while SwiftUI lays out.
        Task { @MainActor in height = new }
    }

    func focused(_ focus: Bool) {
        isFocused = focus
        if focus {
            // Back in the text: the link field was left.
            linkField = nil
        } else {
            bar = nil
            closeSlash()
            unpick()
            flush()
        }
    }

    // MARK: Changing the text

    /// The one way the controller changes the text, so that every change can be undone.
    private func replace(_ range: NSRange, with text: NSAttributedString, select: NSRange, name: String? = nil) {
        guard let view else { return }
        view.breakUndoCoalescing()
        isEditing = true
        defer { isEditing = false }
        guard view.shouldChangeText(in: range, replacementString: text.string) else { return }
        let fresh = NSMutableAttributedString(attributedString: text)
        fresh.removeAttribute(.setAs, range: NSRange(location: 0, length: fresh.length))
        storage.replaceCharacters(in: range, with: fresh)
        view.didChangeText()
        if let name { view.undoManager?.setActionName(name) }
        view.setSelectedRange(NSRange(location: min(select.location, max(storage.length - 1, 0)), length: min(select.length, max(storage.length - 1 - select.location, 0))))
        view.breakUndoCoalescing()
    }

    private func range(of indices: ClosedRange<Int>, in lines: [Line]) -> NSRange {
        NSRange(location: lines[indices.lowerBound].range.location, length: NSMaxRange(lines[indices.upperBound].range) - lines[indices.lowerBound].range.location)
    }

    func line(at location: Int, in lines: [Line]) -> Int {
        lines.firstIndex { NSLocationInRange(location, $0.range) } ?? max(lines.count - 1, 0)
    }

    /// The paragraphs of the chosen blocks, or those the selection touches.
    private func selected(_ lines: [Line]) -> ClosedRange<Int> {
        if let chosen = chosen(lines) { return chosen }
        let selection = view?.selectedRange() ?? NSRange()
        let first = line(at: selection.location, in: lines)
        return first...max(first, line(at: max(NSMaxRange(selection) - 1, selection.location), in: lines))
    }

    /// A paragraph, or the whole table it is in.
    func unit(at index: Int, in lines: [Line]) -> ClosedRange<Int> {
        guard let table = lines[index].cell?.table else { return index...index }
        var first = index, last = index
        while first > 0, lines[first - 1].cell?.table == table { first -= 1 }
        while last + 1 < lines.count, lines[last + 1].cell?.table == table { last += 1 }
        return first...last
    }

    /// Changes what paragraphs are and keeps their words.
    func change(_ indices: some Sequence<Int>, name: String? = nil, _ edit: (inout Minutes.Block) -> Void) {
        let lines = lines, chosen = Set(indices.filter { lines.indices.contains($0) && lines[$0].cell == nil })
        guard let first = chosen.min(), let last = chosen.max(), let view else { return }
        let selection = view.selectedRange(), span = range(of: first...last, in: lines), out = NSMutableAttributedString()
        for i in first...last {
            guard chosen.contains(i) else {
                out.append(storage.attributedSubstring(from: lines[i].range))
                continue
            }
            var block = lines[i].block
            edit(&block)
            let words = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: lines[i].range))
            words.addAttribute(.block, value: BlockBox(block), range: NSRange(location: 0, length: words.length))
            if block.kind == .divider { words.deleteCharacters(in: NSRange(location: 0, length: words.length - 1)) }
            out.append(words)
        }
        replace(span, with: out, select: selection, name: name)
    }

    /// Puts new blocks where paragraphs were.
    private func put(_ blocks: [Minutes.Block], over indices: ClosedRange<Int>, caret: (([Line]) -> NSRange)? = nil, name: String? = nil) {
        let lines = lines
        var span = range(of: indices, in: lines)
        let out = paragraphs(blocks)
        if NSMaxRange(span) == storage.length, blocks.last.map({ $0.kind == .table || $0.kind == .divider }) ?? (span.location == 0) {
            out.append(paragraph(RichText(), BlockBox(.init())))
        }
        span.length = min(span.length, storage.length - span.location)
        replace(span, with: out, select: NSRange(location: span.location, length: 0), name: name)
        if let caret { view?.setSelectedRange(caret(self.lines)) }
    }

    private func endOfWords(_ index: Int) -> ([Line]) -> NSRange {
        { lines in
            let line = lines[min(max(index, 0), lines.count - 1)]
            return NSRange(location: NSMaxRange(line.words), length: 0)
        }
    }

    private func startOfWords(_ index: Int) -> ([Line]) -> NSRange {
        { lines in NSRange(location: lines[min(max(index, 0), lines.count - 1)].range.location, length: 0) }
    }

    // MARK: Commands

    /// For the buttons: without a caret in the text, they act at its end.
    func run(_ command: EditorCommand) {
        if let view, view.window?.firstResponder !== view {
            view.window?.makeFirstResponder(view)
            view.setSelectedRange(NSRange(location: storage.length - 1, length: 0))
            if [.checklist, .table].contains(command), lines.last?.words.length != 0 { _ = insertReturn() }
        }
        perform(command)
    }

    func perform(_ command: EditorCommand) {
        guard let view, view.isEditable, !view.hasMarkedText() else { return }
        switch command {
        case .title: turn(into: .title)
        case .heading: turn(into: .heading)
        case .subheading: turn(into: .subheading)
        case .body: turn(into: .paragraph)
        case .checklist: toggle(list: .task)
        case .bulleted: toggle(list: .bullet)
        case .numbered: toggle(list: .numbered)
        case .table: insertTable()
        case .bold: toggle(.bold)
        case .italic: toggle(.italic)
        case .underline: toggle(.underline)
        case .strikethrough: toggle(.strikethrough)
        case .code: toggle(.code)
        case .duplicate: duplicate()
        case .highlight: toggle(.highlight)
        case .link: editLink()
        case .tick: tick()
        case .moveUp: move(-1)
        case .moveDown: move(1)
        case .find:
            view.window?.makeFirstResponder(view)
            let item = NSMenuItem()
            item.tag = NSTextFinder.Action.showFindInterface.rawValue
            view.performTextFinderAction(item)
        case .pastePlain: paste(.general, plain: true)
        }
    }

    func turn(into kind: Minutes.Block.Kind) {
        let lines = lines
        change(selected(lines)) { block in
            guard block.kind != kind, block.kind != .divider else { return }
            let keepsIndent = block.kind.isList || block.kind == .paragraph
            block = .init(kind, indent: kind.isList && keepsIndent ? block.indent : 0, t: block.t)
        }
    }

    func toggle(list kind: Minutes.Block.Kind) {
        let lines = lines
        let all = selected(lines).allSatisfy { lines[$0].cell != nil || lines[$0].block.kind == kind }
        turn(into: all ? .paragraph : kind)
    }

    func toggle(_ style: RichText.Style) {
        guard let view else { return }
        var selection = view.selectedRange()
        // Of chosen blocks, all their words.
        let lines = lines
        if let chosen = chosen(lines) {
            selection = range(of: chosen, in: lines)
            selection.length = min(selection.length, storage.length - 1 - selection.location)
        }
        guard selection.length > 0 else {
            var typing = view.typingAttributes
            var current = RichText.Style(rawValue: typing[.inlineStyle] as? Int ?? 0)
            current.formSymmetricDifference(style)
            if let box = typing[.block] as? BlockBox {
                let setAs = typing[.setAs] as? SetAs
                typing = look(box, setAs?.setting ?? Setting(), style: current, link: nil)
                typing[.setAs] = setAs
                view.typingAttributes = typing
            }
            activeStyle = current
            return
        }
        let part = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: selection))
        var runs: [(NSRange, RichText.Style)] = []
        part.enumerateAttributes(in: NSRange(location: 0, length: part.length)) { attributes, range, _ in
            runs.append((range, .init(rawValue: attributes[.inlineStyle] as? Int ?? 0)))
        }
        let text = part.string as NSString
        // Line breaks carry no styles and are not asked.
        let all = runs.allSatisfy { $0.1.contains(style) || text.substring(with: $0.0).allSatisfy(\.isNewline) }
        for (range, current) in runs {
            var new = current
            if all { new.remove(style) } else { new.insert(style) }
            if new.isEmpty { part.removeAttribute(.inlineStyle, range: range) } else { part.addAttribute(.inlineStyle, value: new.rawValue, range: range) }
        }
        replace(selection, with: part, select: picked == nil ? selection : NSRange(location: selection.location, length: 0))
        updateTyping()
    }

    // MARK: Links

    /// The whole of the link at `location`, when there is one.
    func link(at location: Int) -> (range: NSRange, address: String)? {
        guard location >= 0, location < storage.length else { return nil }
        var range = NSRange()
        guard let address = storage.attribute(.linkTarget, at: location, longestEffectiveRange: &range, in: NSRange(location: 0, length: storage.length)) as? String
        else { return nil }
        return (range, address)
    }

    /// The field for the address of the selected words, or of the link the caret is in.
    func editLink() {
        guard let view, view.isEditable else { return }
        var selection = view.selectedRange()
        let here = link(at: selection.location) ?? (selection.length == 0 ? link(at: selection.location - 1) : nil)
        if selection.length == 0, let here { selection = here.range }
        openLinkField(selection, address: here?.address ?? "")
    }

    /// Text and address of the link under the card.
    func editLinkCard() {
        guard let card = linkCard else { return }
        openLinkField(card.range, address: card.address, text: storage.rich(card.range).plain)
    }

    private func openLinkField(_ range: NSRange, address: String, text: String? = nil) {
        guard let view else { return }
        hideLinkCard()
        unpick()
        view.window?.makeFirstResponder(view)
        view.setSelectedRange(range)
        let rect = view.rect(of: range.length > 0 ? range : NSRange(location: range.location, length: 0))
        bar = nil
        linkField = LinkFieldState(range: range, address: address, text: text, origin: CGPoint(x: rect.minX, y: rect.maxY + 6))
    }

    func closeLinkField() {
        guard linkField != nil else { return }
        linkField = nil
        view?.window?.makeFirstResponder(view)
        updateSelection()
    }

    /// What the link field was given.
    func commitLink(_ address: String, text: String? = nil) {
        guard let field = linkField else { return }
        closeLinkField()
        setLink(address, on: field.range, text: text == field.text ? nil : text)
    }

    /// Links the words of `selection`, or writes the address itself where nothing is selected; an empty address takes the link away.
    func setLink(_ address: String, on selection: NSRange, text: String? = nil) {
        guard view != nil, NSMaxRange(selection) < storage.length else { return }
        let address = Typing.normalized(address)
        let part: NSMutableAttributedString
        if selection.length == 0 {
            let words = text?.isEmpty == false ? text! : address
            guard !address.isEmpty, let typing = view?.typingAttributes else { return }
            part = NSMutableAttributedString(string: words, attributes: typing)
        } else {
            part = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: selection))
            if let text, !text.isEmpty {
                part.replaceCharacters(in: NSRange(location: 0, length: part.length), with: text)
            }
        }
        let all = NSRange(location: 0, length: part.length)
        part.removeAttribute(.link, range: all)
        if address.isEmpty { part.removeAttribute(.linkTarget, range: all) } else { part.addAttribute(.linkTarget, value: address, range: all) }
        replace(selection, with: part, select: NSRange(location: selection.location + (selection.length == 0 ? part.length : 0), length: selection.length == 0 ? 0 : part.length))
        updateSelection()
    }

    /// The pointer is over a link, over the card of one, or elsewhere.
    func hoverLink(at location: Int?, point: CGPoint) {
        if linkCard?.frame.insetBy(dx: -6, dy: -8).contains(point) == true {
            leaving?.cancel()
            leaving = nil
            return
        }
        guard let location, let found = link(at: location), linkField == nil, slash == nil else {
            resting?.task.cancel()
            resting = nil
            leaveLinkCard()
            return
        }
        if linkCard?.range == found.range {
            leaving?.cancel()
            leaving = nil
            return
        }
        guard resting?.range != found.range else { return }
        resting?.task.cancel()
        resting = (found.range, Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.4))
            if !Task.isCancelled { self?.showLinkCard(found.range) }
        })
    }

    func showLinkCard(_ range: NSRange) {
        guard let view, let found = link(at: range.location) else { return }
        leaving?.cancel()
        leaving = nil
        let rect = view.rect(of: NSRange(location: range.location, length: 1)), size = LinkCardView.size
        // Under the words, or above them at the foot of what is visible.
        let below = rect.maxY + 4 + size.height <= view.visibleRect.maxY - view.covered
        linkCard = LinkCardState(range: found.range, address: found.address,
                                 frame: CGRect(x: max(view.gutter, min(rect.minX, view.bounds.width - view.gutter - size.width)),
                                               y: below ? rect.maxY + 4 : rect.minY - 4 - size.height, width: size.width, height: size.height))
    }

    /// A moment to get from the words to the card.
    func leaveLinkCard() {
        guard linkCard != nil, leaving == nil else { return }
        leaving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.3))
            if !Task.isCancelled { self?.hideLinkCard() }
        }
    }

    func stayOnLinkCard() {
        leaving?.cancel()
        leaving = nil
    }

    func hideLinkCard() {
        resting?.task.cancel()
        leaving?.cancel()
        (resting, leaving) = (nil, nil)
        if linkCard != nil { linkCard = nil }
    }

    func copyLink() {
        guard let card = linkCard else { return }
        pasteboard.clearContents()
        pasteboard.setString(card.address, forType: .string)
        hideLinkCard()
    }

    func openLink(_ address: String) {
        hideLinkCard()
        if let url = URL(string: address), ["http", "https", "mailto"].contains(url.scheme) { NSWorkspace.shared.open(url) }
    }

    func removeLink() {
        guard let card = linkCard else { return }
        hideLinkCard()
        setLink("", on: card.range)
    }

    /// Ticks or unticks the selected tasks, or the one at `index`.
    func tick(_ index: Int? = nil) {
        let lines = lines
        let tasks = (index.map { $0...$0 } ?? selected(lines)).filter { lines.indices.contains($0) && lines[$0].block.kind == .task }
        guard !tasks.isEmpty else { return }
        let done = !tasks.allSatisfy { lines[$0].block.done }
        change(tasks, name: tr("Tick the task")) { $0.done = done }
        if done { tasks.forEach { view?.animateTick($0) } }
    }

    func set(_ action: Minutes.Action, at index: Int) {
        change([index]) { $0.action = action }
    }

    func indent(_ step: Int) {
        let lines = lines
        change(selected(lines)) { block in
            if block.kind.isList || block.kind == .paragraph { block.indent = min(max(block.indent + step, 0), Minutes.Block.deepest) }
        }
    }

    /// One place up (-1) or down (1): the chosen or selected paragraphs, a table as a whole.
    func move(_ step: Int) {
        let lines = lines, chosen = selected(lines)
        let span = unit(at: chosen.lowerBound, in: lines).lowerBound...unit(at: chosen.upperBound, in: lines).upperBound
        if step < 0 {
            guard span.lowerBound > 0 else { return }
            move(span, before: unit(at: span.lowerBound - 1, in: lines).lowerBound)
        } else {
            guard span.upperBound + 1 < lines.count else { return }
            move(span, before: unit(at: span.upperBound + 1, in: lines).upperBound + 1)
        }
    }

    /// Takes paragraphs to stand before the one at `target`; the caret keeps its place in them, and chosen blocks stay chosen.
    func move(_ span: ClosedRange<Int>, before target: Int) {
        let lines = lines
        // New minutes may have come while the block was held.
        guard let view, span.lowerBound >= 0, span.upperBound < lines.count, (0...lines.count).contains(target),
              target < span.lowerBound || target > span.upperBound + 1 else { return }
        let moved = range(of: span, in: lines)
        let other = target < span.lowerBound ? range(of: target...(span.lowerBound - 1), in: lines) : range(of: (span.upperBound + 1)...(target - 1), in: lines)
        let out = NSMutableAttributedString()
        let up = target < span.lowerBound
        out.append(storage.attributedSubstring(from: up ? moved : other))
        out.append(storage.attributedSubstring(from: up ? other : moved))
        let whole = NSUnionRange(moved, other)
        // The end of the text stays a place to write.
        if NSMaxRange(whole) == storage.length, let last = out.attribute(.block, at: out.length - 1, effectiveRange: nil) as? BlockBox,
           last.cell != nil || last.block.kind == .divider {
            out.append(paragraph(RichText(), BlockBox(.init())))
        }
        let selection = view.selectedRange()
        let inside = NSLocationInRange(selection.location, moved) ? selection.location - moved.location : 0
        let kept = picked.flatMap { span.contains($0.anchor) && span.contains($0.head) ? $0 : nil }
        replace(whole, with: out, select: NSRange(location: (up ? whole.location : whole.location + other.length) + inside, length: selection.length),
                name: tr("Move"))
        if let kept {
            let shift = (up ? target : target - span.count) - span.lowerBound
            pick(kept.anchor + shift, kept.head + shift)
        }
    }

    /// Takes whole blocks away. The caret goes to the end of what was before them.
    func delete(_ indices: ClosedRange<Int>) {
        let lines = lines
        guard lines.indices.contains(indices.lowerBound), lines.indices.contains(indices.upperBound) else { return }
        let span = unit(at: indices.lowerBound, in: lines).lowerBound...unit(at: indices.upperBound, in: lines).upperBound
        unpick()
        if span.count == lines.count {
            replace(NSRange(location: 0, length: storage.length), with: paragraphs([.init()]), select: NSRange(), name: tr("Delete"))
            return
        }
        var range = range(of: span, in: lines)
        var out = NSAttributedString()
        // The last paragraph leaves a place to write when what is before it has none.
        if span.upperBound == lines.count - 1, span.lowerBound > 0, lines[span.lowerBound - 1].cell != nil || lines[span.lowerBound - 1].block.kind == .divider {
            out = paragraph(RichText(), BlockBox(.init()))
        }
        range.length = min(range.length, storage.length - range.location)
        let caret = span.lowerBound > 0 ? NSMaxRange(lines[span.lowerBound - 1].words) : 0
        replace(range, with: out, select: NSRange(location: caret, length: 0), name: tr("Delete"))
    }

    func delete(unit index: Int) {
        let lines = lines
        if lines.indices.contains(index) { delete(unit(at: index, in: lines)) }
    }

    /// A copy of the chosen blocks, or of the one with the caret, right after them.
    func duplicate() {
        let lines = lines
        guard !lines.isEmpty, let view else { return }
        let chosen = selected(lines)
        let span = unit(at: chosen.lowerBound, in: lines).lowerBound...unit(at: chosen.upperBound, in: lines).upperBound
        let selection = view.selectedRange(), start = lines[span.lowerBound].range.location
        var blocks = storage.blocks(Array(lines[span]))
        blocks += blocks
        let wasPicked = picked != nil
        put(blocks, over: span, name: tr("Duplicate"))
        let copy = (span.lowerBound + span.count)...(span.upperBound + span.count)
        if wasPicked {
            pick(copy.lowerBound, copy.upperBound)
        } else {
            let now = self.lines
            guard now.indices.contains(copy.lowerBound) else { return }
            view.setSelectedRange(NSRange(location: now[copy.lowerBound].range.location + max(selection.location - start, 0), length: selection.length))
        }
    }

    // MARK: Chosen blocks

    /// The paragraphs of the chosen blocks, tables whole.
    func chosen(_ lines: [Line]) -> ClosedRange<Int>? {
        guard let picked, lines.indices.contains(picked.anchor), lines.indices.contains(picked.head) else { return nil }
        let a = unit(at: picked.anchor, in: lines), b = unit(at: picked.head, in: lines)
        return min(a.lowerBound, b.lowerBound)...max(a.upperBound, b.upperBound)
    }

    var chosen: ClosedRange<Int>? { picked == nil ? nil : chosen(lines) }

    /// Chooses blocks as blocks, from the line `anchor` to the line `head`.
    func pick(_ anchor: Int, _ head: Int? = nil) {
        let lines = lines
        guard let view, view.isEditable, !lines.isEmpty else { return }
        let clamp = { min(max($0, 0), lines.count - 1) }
        picked = (clamp(anchor), clamp(head ?? anchor))
        closeSlash()
        hideLinkCard()
        (bar, linkField) = (nil, nil)
        let line = lines[picked!.head]
        isEditing = true
        view.setSelectedRange(NSRange(location: line.range.location, length: 0))
        isEditing = false
        view.showCaret(false)
        updateTyping()
        view.scrollRangeToVisible(line.range)
        view.needsDisplay = true
    }

    func pickAll() { pick(0, lines.count - 1) }

    func unpick() {
        guard picked != nil else { return }
        picked = nil
        view?.showCaret(true)
        view?.needsDisplay = true
    }

    /// ↑ and ↓: to the block before or after, or with ⇧ one more or one less.
    func step(_ direction: Int, extend: Bool) {
        let lines = lines
        guard let picked, lines.indices.contains(picked.head) else { return }
        let here = unit(at: picked.head, in: lines)
        var next = direction < 0 ? here.lowerBound - 1 : here.upperBound + 1
        guard lines.indices.contains(next) else { return extend ? () : pick(picked.head) }
        next = unit(at: next, in: lines).lowerBound
        pick(extend ? picked.anchor : next, next)
    }

    /// Return: back into the text, at the end of the chosen blocks.
    func enterPicked() {
        let lines = lines
        guard let view, let chosen = chosen(lines) else { return }
        unpick()
        view.setSelectedRange(NSRange(location: NSMaxRange(lines[chosen.upperBound].words), length: 0))
        updateSelection()
    }

    func deletePicked() {
        if let chosen { delete(chosen) }
    }

    /// ⌘A: the words of the block first, then every block.
    func selectAll() {
        let lines = lines
        guard let view, !lines.isEmpty else { return }
        let selection = view.selectedRange(), words = lines[line(at: selection.location, in: lines)].words
        if picked == nil, words.length > 0, NSUnionRange(selection, words) == words, selection != words {
            view.setSelectedRange(words)
        } else {
            pickAll()
        }
    }

    /// The '+' of the gutter: an empty line under the block at `index`, or above it, with the '/' menu open.
    func addBlock(at index: Int, above: Bool) {
        let lines = lines
        guard let view, lines.indices.contains(index) else { return }
        unpick()
        hideLinkCard()
        view.window?.makeFirstResponder(view)
        let span = unit(at: index, in: lines), line = lines[index]
        // An empty line is already the place.
        var at = line.range.location
        if above || line.cell != nil || line.block.kind != .paragraph || line.words.length > 0 {
            at = above ? lines[span.lowerBound].range.location : NSMaxRange(lines[span.upperBound].range)
            let indent = line.block.kind.isList || line.block.kind == .paragraph ? line.block.indent : 0
            replace(NSRange(location: at, length: 0), with: paragraph(RichText(), BlockBox(.init(indent: indent))), select: NSRange(location: at, length: 0))
        }
        view.setSelectedRange(NSRange(location: at, length: 0))
        view.insertText("/", replacementRange: view.selectedRange())
        slash?.added = true
    }

    // MARK: Tables

    /// Two columns and a header, as Notes starts one.
    func insertTable() {
        let lines = lines
        guard !lines.isEmpty else { return }
        let index = selected(lines).upperBound
        guard lines[index].cell == nil else { return }
        let empty = lines[index].words.length == 0 && lines[index].block.kind != .divider
        let table = Minutes.Block.table(Array(repeating: [RichText(), RichText()], count: 2))
        var blocks = empty ? [] : storage.blocks([lines[index]])
        let at = index + blocks.count
        blocks.append(table)
        if index + 1 >= lines.count || lines[index + 1].cell != nil { blocks.append(.init()) }
        put(blocks, over: index...index, caret: startOfWords(at), name: tr("Table"))
    }

    enum TableChange { case rowAbove, rowBelow, columnBefore, columnAfter, deleteRow, deleteColumn, delete }

    /// Changes the table the paragraph at `index` is in.
    func edit(table change: TableChange, at index: Int) {
        let lines = lines
        guard lines.indices.contains(index), let cell = lines[index].cell else { return }
        let span = unit(at: index, in: lines)
        var rows = storage.blocks(Array(lines[span]))[0].rows
        var row = cell.row, column = cell.column
        switch change {
        case .rowAbove, .rowBelow:
            if change == .rowBelow { row += 1 }
            rows.insert(Array(repeating: RichText(), count: cell.columns), at: row)
        case .columnBefore, .columnAfter:
            if change == .columnAfter { column += 1 }
            rows = rows.map { var out = $0; out.insert(RichText(), at: column); return out }
        case .deleteRow:
            rows.remove(at: row)
            row = min(row, rows.count - 1)
        case .deleteColumn:
            rows = rows.map { var out = $0; out.remove(at: column); return out }
            column = min(column, cell.columns - 2)
        case .delete: break
        }
        if change == .delete || rows.isEmpty || rows[0].isEmpty { return delete(unit: index) }
        let columns = rows[0].count, target = span.lowerBound + row * columns + column
        var blocks = [Minutes.Block.table(rows)]
        if span.upperBound + 1 >= lines.count { blocks.append(.init()) }
        put(blocks, over: span, caret: endOfWords(target), name: tr("Table"))
    }

    // MARK: Keys

    /// Return, as Notes does it: a list goes on and ends at an empty item, a heading is followed by body text.
    private func insertReturn() -> Bool {
        guard let view else { return false }
        if view.selectedRange().length > 0 { view.delete(nil) }
        linkAddress(before: view.selectedRange().location)
        let lines = lines, at = view.selectedRange().location, index = line(at: at, in: lines), line = lines[index]
        let block = line.block, empty = line.words.length == 0
        if line.cell != nil {
            view.insertText("\u{2028}", replacementRange: view.selectedRange())
            return true
        }
        if block.kind.isList, empty {
            change([index]) { $0 = block.indent > 0 ? .init($0.kind, indent: $0.indent - 1) : .init() }
            return true
        }
        if block.kind == .quote, empty {
            change([index]) { $0 = .init() }
            return true
        }
        var next = Minutes.Block(block.kind.isHeading || block.kind == .divider ? .paragraph : block.kind, indent: block.kind.isHeading ? 0 : block.indent)
        if block.kind == .divider {
            put([block, next], over: index...index, caret: startOfWords(index + 1))
            return true
        }
        if at == line.range.location, !empty {
            // At the start of a line, a new one opens above it and the line keeps what it is.
            replace(NSRange(location: at, length: 0), with: paragraph(RichText(), BlockBox(next)), select: NSRange(location: at + 1, length: 0))
            return true
        }
        let out = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: NSRange(location: line.range.location, length: at - line.range.location)))
        out.append(NSAttributedString(string: "\n", attributes: [.block: line.box]))
        let rest = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: NSRange(location: at, length: NSMaxRange(line.range) - at)))
        next.t = nil
        rest.addAttribute(.block, value: BlockBox(next), range: NSRange(location: 0, length: rest.length))
        let start = line.range.location + out.length
        out.append(rest)
        replace(line.range, with: out, select: NSRange(location: start, length: 0))
        return true
    }

    /// Backspace at the start of a paragraph: an item becomes body text first.
    private func deleteBack() -> Bool {
        guard let view, view.selectedRange().length == 0 else { return false }
        let lines = lines, at = view.selectedRange().location, index = line(at: at, in: lines), line = lines[index]
        guard at == line.range.location else { return false }
        if line.cell != nil { return true }
        let block = line.block, empty = line.words.length == 0
        if block.kind != .paragraph, block.kind != .divider {
            change([index]) { $0 = .init(t: $0.t) }
            return true
        }
        if block.indent > 0 {
            change([index]) { $0.indent -= 1 }
            return true
        }
        if index == 0 {
            if empty, lines.count > 1 { delete(unit: 0) }
            return true
        }
        let previous = lines[index - 1]
        if previous.block.kind == .divider {
            replace(previous.range, with: NSAttributedString(), select: NSRange(location: previous.range.location, length: 0))
            return true
        }
        if previous.cell != nil {
            if empty, index < lines.count - 1 { replace(line.range, with: NSAttributedString(), select: NSRange(location: at - 1, length: 0)) } else {
                view.setSelectedRange(NSRange(location: NSMaxRange(previous.words), length: 0))
            }
            return true
        }
        if block.kind == .divider {
            delete(unit: index)
            return true
        }
        return false
    }

    private func tab(_ step: Int) -> Bool {
        guard let view else { return false }
        let lines = lines, index = line(at: view.selectedRange().location, in: lines), line = lines[index]
        if let cell = line.cell {
            let next = index + step
            if lines.indices.contains(next), lines[next].cell?.table == cell.table {
                view.setSelectedRange(lines[next].words)
            } else if step > 0 {
                edit(table: .rowBelow, at: index)
                // The new row stands after this one; its first cell is next.
                let now = self.lines
                view.setSelectedRange(NSRange(location: now[min(index + 1, now.count - 1)].range.location, length: 0))
            }
            return true
        }
        indent(step)
        return true
    }

    // MARK: Markdown and '/'

    /// Signs typed become what they stand for, as in Notion: at the start of a line, around words, and after an address.
    private func convertTyped() {
        guard let view, !view.hasMarkedText(), typed.count == 1, view.selectedRange().length == 0 else { return }
        let at = view.selectedRange().location
        let lines = lines, index = line(at: at, in: lines), line = lines[index]
        guard at > line.range.location else { return }
        let before = (storage.string as NSString).substring(with: NSRange(location: line.range.location, length: at - line.range.location))
        if typed == " " || typed == "-", line.cell == nil, var block = Typing.block(for: before, in: line.block) {
            block.indent = block.kind.isList ? line.block.indent : 0
            later(index, line.range) { self.turnTyped(index, into: block, dropping: before.utf16.count) }
        } else if typed == " " {
            if Typing.addressEnding(String(before.dropLast())) != nil { later(index, line.range) { self.linkAddress(before: at - 1, caret: at) } }
        } else if "*_~`=)".contains(typed), let mark = Typing.mark(endingIn: before) {
            later(index, line.range) { self.apply(mark, at: line.range.location) }
        }
    }

    /// Once the typed character is in, so that undo gives back what was typed.
    private func later(_ index: Int, _ range: NSRange, _ change: @escaping @MainActor () -> Void) {
        guard let view else { return }
        view.breakUndoCoalescing()
        Task { @MainActor in
            let now = self.lines
            if now.indices.contains(index), now[index].range == range, self.view === view { change() }
        }
    }

    private func turnTyped(_ index: Int, into block: Minutes.Block, dropping prefix: Int) {
        let line = lines[index]
        let rest = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: line.range))
        rest.deleteCharacters(in: NSRange(location: 0, length: prefix))
        rest.addAttribute(.block, value: BlockBox(block), range: NSRange(location: 0, length: rest.length))
        var caret = line.range.location
        if block.kind == .divider {
            rest.append(paragraph(RichText(), BlockBox(.init())))
            caret += 1
        }
        replace(line.range, with: rest, select: NSRange(location: caret, length: 0))
    }

    /// Takes the marks away and styles the words between them; what is typed next is plain again.
    private func apply(_ mark: Typing.Mark, at start: Int) {
        guard let view else { return }
        let whole = NSRange(location: start + mark.range.lowerBound, length: mark.range.count)
        let inner = NSRange(location: start + mark.inner.lowerBound, length: mark.inner.count)
        // Inside code, signs are signs.
        guard !RichText.Style(rawValue: storage.attribute(.inlineStyle, at: whole.location, effectiveRange: nil) as? Int ?? 0).contains(.code) else { return }
        let part = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: inner))
        var runs: [(NSRange, RichText.Style)] = []
        part.enumerateAttributes(in: NSRange(location: 0, length: part.length)) { attributes, range, _ in
            runs.append((range, .init(rawValue: attributes[.inlineStyle] as? Int ?? 0)))
        }
        for (range, style) in runs where !mark.style.isEmpty { part.addAttribute(.inlineStyle, value: style.union(mark.style).rawValue, range: range) }
        if let link = mark.link { part.addAttribute(.linkTarget, value: link, range: NSRange(location: 0, length: part.length)) }
        replace(whole, with: part, select: NSRange(location: whole.location + part.length, length: 0))
        var typing = view.typingAttributes
        if let box = typing[.block] as? BlockBox, let setAs = typing[.setAs] as? SetAs {
            let style = RichText.Style(rawValue: typing[.inlineStyle] as? Int ?? 0).subtracting(mark.style)
            typing = look(box, setAs.setting, style: style, link: nil)
            typing[.setAs] = setAs
            view.typingAttributes = typing
            activeStyle = style
        }
    }

    /// Makes a link of the address that ends at `end`, if one does; the caret goes back to `caret`.
    private func linkAddress(before end: Int, caret: Int? = nil) {
        guard let view else { return }
        let lines = lines, line = lines[line(at: end, in: lines)]
        guard end > line.range.location else { return }
        let words = NSRange(location: line.range.location, length: end - line.range.location)
        guard let found = Typing.addressEnding((storage.string as NSString).substring(with: words)) else { return }
        let range = NSRange(location: words.location + found.range.lowerBound, length: found.range.count)
        guard storage.attribute(.linkTarget, at: range.location, effectiveRange: nil) == nil,
              !RichText.Style(rawValue: storage.attribute(.inlineStyle, at: range.location, effectiveRange: nil) as? Int ?? 0).contains(.code) else { return }
        let part = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
        part.addAttribute(.linkTarget, value: found.link, range: NSRange(location: 0, length: part.length))
        replace(range, with: part, select: NSRange(location: caret ?? end, length: 0))
        view.breakUndoCoalescing()
    }

    private func updateSlash() {
        guard let view else { return }
        let selection = view.selectedRange()
        guard !view.hasMarkedText(), storage.length > 0 else { return }
        let lines = lines, line = lines[line(at: selection.location, in: lines)]
        let text = storage.string as NSString
        func close() { if slash != nil { slash = nil } }
        guard line.cell == nil, line.block.kind != .divider, selection.length == 0 else { return close() }
        // Only a '/' just typed, at the start or after a blank, opens it; one that was there already stays text.
        var state: SlashMenuState
        if let open = slash, open.start >= line.range.location, selection.location > open.start, text.substring(with: NSRange(location: open.start, length: 1)) == "/" {
            state = open
        } else {
            let start = selection.location - 1
            guard typed == "/", start >= line.range.location, text.substring(with: NSRange(location: start, length: 1)) == "/",
                  start == line.range.location || text.substring(with: NSRange(location: start - 1, length: 1)).allSatisfy(\.isWhitespace) else { return close() }
            state = SlashMenuState(start: start)
        }
        let query = text.substring(with: NSRange(location: state.start + 1, length: selection.location - state.start - 1))
        if query.first?.isWhitespace == true { return close() }
        if query != state.query { (state.query, state.selected) = (query, 0) }
        state.hasText = state.start > line.range.location || selection.location < NSMaxRange(line.words)
        // Where the line is once the text has followed the caret there.
        view.scrollRangeToVisible(selection)
        state.line = view.rect(of: NSRange(location: state.start, length: 1))
        let visible = view.visibleRect
        let under = visible.maxY - view.covered - state.line.maxY - 12, over = state.line.minY - visible.minY - 12
        state.room = .greatestFiniteMagnitude
        let all = state.height
        state.below = under >= all || under >= over
        state.room = max(state.below ? under : over, 4 * SlashMenuState.row)
        state.selected = min(state.selected, max(state.items.count - 1, 0))
        let new = state.items.isEmpty ? nil : state
        if slash != new { slash = new }
    }

    /// Esc and a click elsewhere: what '+' put there goes again.
    func closeSlash() {
        guard let open = slash else { return }
        slash = nil
        guard open.added, open.query.isEmpty, open.start < storage.length, (storage.string as NSString).substring(with: NSRange(location: open.start, length: 1)) == "/" else { return }
        replace(NSRange(location: open.start, length: 1), with: NSAttributedString(), select: NSRange(location: open.start, length: 0))
    }

    /// The pointer over a row chooses it, as the arrows do.
    func slashPoint(_ item: SlashMenuState.Item) {
        guard var state = slash, let index = state.items.firstIndex(of: item), state.selected != index else { return }
        state.selected = index
        slash = state
    }

    /// Takes the '/' and what was typed after it away, then turns the line into the block, or puts the block after its words.
    func choose(_ item: SlashMenuState.Item) {
        guard let slash, let view else { return }
        self.slash = nil
        let lines = lines, index = line(at: slash.start, in: lines), line = lines[index]
        let old = line.block, choice = item.choice
        let end = min(slash.start + 1 + (slash.query as NSString).length, NSMaxRange(line.words))
        let before = storage.rich(NSRange(location: line.range.location, length: slash.start - line.range.location))
        let after = storage.rich(NSRange(location: end, length: NSMaxRange(line.words) - end))
        var words = before + after
        var block = Minutes.Block(choice.kind, indent: choice.kind.isList ? old.indent : 0, t: old.t)
        var blocks: [Minutes.Block] = [], at = index, offset = before.plain.utf16.count
        // A new block goes under a line that keeps its words.
        if !item.turns, !words.isBlank {
            var kept = old
            kept.text = words.trimmed
            blocks.append(kept)
            (words, offset, at, block.t) = (RichText(), 0, index + 1, nil)
        } else if old.kind == choice.kind {
            block = old
        }
        switch choice {
        case .table:
            blocks.append(.table(Array(repeating: [RichText(), RichText()], count: 2)))
            if index + 1 >= lines.count || lines[index + 1].cell != nil { blocks.append(.init()) }
            offset = 0
        case .divider:
            blocks += [block, .init()]
            (at, offset) = (at + 1, 0)
        default:
            block.text = words
            blocks.append(block)
        }
        put(blocks, over: index...index, caret: { lines in
            NSRange(location: lines[min(at, lines.count - 1)].range.location + offset, length: 0)
        }, name: choice.title)
        view.window?.makeFirstResponder(view)
    }

    /// For the snapshots: the menu as if '/' was typed on a new line at the end.
    func openSlash() {
        guard let view else { return }
        view.window?.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: storage.length - 1, length: 0))
        if lines.last?.words.length != 0 { _ = insertReturn() }
        // On a list, a second Return leaves it.
        if lines.last?.block.kind.isList == true { _ = insertReturn() }
        view.insertText("/", replacementRange: view.selectedRange())
    }

    #if DEBUG
        /// For the snapshots: some words selected, so that the bar over them shows.
        func selectSample() {
            guard let view else { return }
            view.window?.makeFirstResponder(view)
            let lines = lines
            guard let line = lines.first(where: { $0.block.kind == .paragraph && $0.words.length > 40 }) else { return }
            view.setSelectedRange(NSRange(location: line.range.location + 4, length: 17))
        }

        /// The pointer over the table, so that its handle and '+' show, and the caret in it.
        func hoverSample() {
            guard let view else { return }
            view.window?.makeFirstResponder(view)
            guard let line = lines.first(where: { $0.cell?.row == 1 }) else { return }
            view.setSelectedRange(NSRange(location: NSMaxRange(line.words), length: 0))
            view.scrollRangeToVisible(line.range)
            let rect = view.rect(of: line.range)
            view.hover(CGPoint(x: rect.minX + 20, y: rect.midY))
        }
    #endif

    // MARK: Pasteboard

    static let blocksType = NSPasteboard.PasteboardType("vn.io.kyng.quorum.blocks")
    static let markdownType = NSPasteboard.PasteboardType("net.daringfireball.markdown")
    static let copyTypes: [NSPasteboard.PasteboardType] = [blocksType, .html, .rtf, markdownType, .string]

    /// The selected words; a selection over several paragraphs keeps what each is.
    var selectedBlocks: [Minutes.Block] {
        guard let view else { return [] }
        if let chosen { return storage.blocks(Array(lines[chosen])) }
        let selection = view.selectedRange()
        guard selection.length > 0 else { return [] }
        let lines = lines, chosen = selected(lines)
        // Some words of one paragraph are only words.
        if chosen.count == 1, NSMaxRange(selection) <= NSMaxRange(lines[chosen.lowerBound].words), selection.length < lines[chosen.lowerBound].words.length || lines[chosen.lowerBound].cell != nil {
            return [.init(.paragraph, storage.rich(selection))]
        }
        var out: [Minutes.Block] = [], table: [Line] = []
        func close() {
            if !table.isEmpty { out += storage.blocks(table) }
            table = []
        }
        for i in chosen {
            let line = lines[i]
            if line.cell != nil {
                // A table goes whole.
                if table.first?.cell?.table != line.cell?.table { close(); table = unit(at: i, in: lines).map { lines[$0] } }
                continue
            }
            close()
            var block = line.block
            let words = NSIntersectionRange(selection, line.words)
            if block.kind != .divider { block.text = storage.rich(words.length > 0 ? words : NSRange(location: line.range.location, length: 0)) }
            out.append(block)
        }
        close()
        return out
    }

    func write(_ type: NSPasteboard.PasteboardType, to board: NSPasteboard) -> Bool {
        let blocks = selectedBlocks
        guard !blocks.isEmpty else { return false }
        switch type {
        case Self.blocksType:
            guard let data = try? JSONEncoder().encode(blocks) else { return false }
            return board.setData(data, forType: type)
        case .html: return board.setString(ClipboardText.html(blocks), forType: type)
        case .rtf:
            let html = Data(ClipboardText.html(blocks).utf8)
            guard let rich = NSAttributedString(html: html, options: [.characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil),
                  let rtf = rich.rtf(from: NSRange(location: 0, length: rich.length)) else { return false }
            return board.setData(rtf, forType: type)
        case Self.markdownType: return board.setString(ClipboardText.markdown(blocks), forType: type)
        case .string: return board.setString(ClipboardText.plain(blocks), forType: type)
        default: return false
        }
    }

    @discardableResult
    func paste(_ board: NSPasteboard, plain: Bool = false) -> Bool {
        let text = board.string(forType: .string)
        // An address pasted over words links them.
        if !plain, picked == nil, let view, view.selectedRange().length > 0, let text, let address = Typing.address(text.trimmingCharacters(in: .whitespacesAndNewlines)) {
            setLink(address, on: view.selectedRange())
            return true
        }
        var blocks: [Minutes.Block]?
        if !plain {
            if let data = board.data(forType: Self.blocksType) { blocks = try? JSONDecoder().decode([Minutes.Block].self, from: data) }
            if blocks == nil, let html = board.string(forType: .html) {
                let read = Minutes.Block.html(html)
                if !read.isEmpty { blocks = read }
            }
            if blocks == nil, let rtf = board.data(forType: .rtf) ?? board.data(forType: .rtfd),
               let rich = NSAttributedString(rtf: rtf, documentAttributes: nil) ?? NSAttributedString(rtfd: rtf, documentAttributes: nil) {
                blocks = ClipboardText.blocks(rich)
            }
            if blocks == nil, let text { blocks = Minutes.Block.markdown(text) }
        }
        if blocks == nil, let text {
            let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
            blocks = (lines.count > 1 && lines.last == "" ? lines.dropLast() : lines[...]).map { .init(.paragraph, RichText($0)) }
        }
        guard let blocks, !blocks.isEmpty else { return false }
        let linked = blocks.map { $0.linkingAddresses() }
        if let chosen { insert(linked, after: chosen) } else { insert(linked, plain: plain) }
        return true
    }

    /// Onto chosen blocks: whole blocks after them, chosen in their place.
    private func insert(_ blocks: [Minutes.Block], after chosen: ClosedRange<Int>) {
        let lines = lines
        let added = paragraphs(blocks).lines.count
        put(storage.blocks(Array(lines[chosen])) + blocks, over: chosen, name: tr("Paste"))
        pick(chosen.upperBound + 1, chosen.upperBound + added)
    }

    /// Words go into the paragraph at the caret and keep it what it is; whole blocks go in as they are.
    private func insert(_ blocks: [Minutes.Block], plain: Bool) {
        guard let view else { return }
        if view.selectedRange().length > 0 { view.delete(nil) }
        let lines = lines, at = view.selectedRange().location, index = line(at: at, in: lines), line = lines[index]
        let words = plain || (blocks.count == 1 && blocks[0].kind == .paragraph) || line.cell != nil
        if words {
            guard let typing = view.typingAttributes[.block] as? BlockBox else { return }
            let out = NSMutableAttributedString()
            for (i, block) in blocks.enumerated() {
                if i > 0 {
                    // Inside a cell lines break; elsewhere each becomes a paragraph like this one.
                    if line.cell != nil { out.append(NSAttributedString(string: "\u{2028}", attributes: [.block: typing])) } else {
                        var next = line.block
                        (next.done, next.t, next.owner, next.due, next.dueDate, next.part) = (false, nil, nil, nil, nil, nil)
                        out.append(NSAttributedString(string: "\n", attributes: [.block: BlockBox(next)]))
                    }
                }
                let text = block.kind == .table ? RichText(block.rows.map { $0.map(\.plain).joined(separator: "\t") }.joined(separator: "\n")) : block.text
                out.append(attributed(text, typing))
            }
            replace(view.selectedRange(), with: out, select: NSRange(location: at + out.length, length: 0), name: tr("Paste"))
            return
        }
        let before = storage.rich(NSRange(location: line.range.location, length: at - line.range.location))
        let after = storage.rich(NSRange(location: at, length: NSMaxRange(line.words) - at))
        var out: [Minutes.Block] = []
        if !before.isEmpty { var head = line.block; head.text = before; out.append(head) }
        out += blocks
        let caret = index + out.count - 1
        if !after.isEmpty { var tail = Minutes.Block(line.block.kind, indent: line.block.indent); tail.text = after; out.append(tail) }
        if index + 1 >= lines.count, out.last.map({ $0.kind == .table || $0.kind == .divider }) == true { out.append(.init()) }
        // A table takes as many paragraphs as it has cells.
        let count = paragraphs(Array(out.prefix(caret - index + 1))).lines.count
        put(out, over: index...index, caret: endOfWords(index + count - 1), name: tr("Paste"))
    }
}

// MARK: - The text view's questions

extension DocumentController: NSTextViewDelegate {
    func undoManager(for _: NSTextView) -> UndoManager? { history }

    func textView(_ textView: NSTextView, shouldChangeTextIn affected: NSRange, replacementString: String?) -> Bool {
        typed = replacementString ?? ""
        guard isEditing || picked == nil else {
            // Undo and redo change the text under chosen blocks, which then are no longer chosen.
            if textView.undoManager?.isUndoing != true, textView.undoManager?.isRedoing != true, replacementString != nil { return false }
            unpick()
            return true
        }
        guard !isEditing, let replacement = replacementString, textView.undoManager?.isUndoing != true, textView.undoManager?.isRedoing != true else { return true }
        let storage = storage, length = storage.length
        guard length > 0 else { return true }
        let lines = storage.lines
        var range = affected
        let index = line(at: min(range.location, length - 1), in: lines), first = lines[index]
        if first.block.kind == .divider, range.length == 0, !replacement.isEmpty, !replacement.hasPrefix("\n") {
            // Nothing is written on a divider; it goes on the line under it.
            let after = NSMaxRange(first.range)
            replace(NSRange(location: after, length: 0), with: paragraph(RichText(), BlockBox(.init())), select: NSRange(location: after, length: 0))
            textView.insertText(replacement, replacementRange: NSRange(location: after, length: 0))
            return false
        }
        if first.cell != nil, replacement.contains("\n"), range.length == 0 {
            textView.insertText(replacement.replacingOccurrences(of: "\n", with: "\u{2028}"), replacementRange: range)
            return false
        }
        guard range.length > 0 else { return true }
        let end = NSMaxRange(range)
        if range.location == 0, end >= length - 1, replacement.isEmpty, lines.count > 1 {
            replace(NSRange(location: 0, length: length), with: paragraphs([.init()]), select: NSRange())
            return false
        }
        // The last line break stays.
        if end == length, !replacement.hasSuffix("\n") {
            range.length -= 1
            replace(range, with: NSAttributedString(string: replacement, attributes: textView.typingAttributes),
                    select: NSRange(location: range.location + replacement.utf16.count, length: 0))
            return false
        }
        // Cells must stay cells: a change over their borders only empties them.
        let touched = lines.filter { NSIntersectionRange($0.range, range).length > 0 }
        let endsIn = lines[line(at: min(end, length - 1), in: lines)]
        guard touched.contains(where: { $0.cell != nil }) || endsIn.cell != nil else { return true }
        if touched.count == 1, end <= NSMaxRange(touched[0].words) { return true }
        let tables = Set(touched.compactMap(\.cell?.table))
        let whole = range.location == touched.first?.range.location && end == touched.last.map({ NSMaxRange($0.range) })
            && lines.allSatisfy { $0.cell.map { !tables.contains($0.table) } ?? true || NSIntersectionRange($0.range, range).length == $0.range.length }
        if whole { return true }
        // One empty paragraph before a table may go.
        if touched.count == 1, touched[0].cell == nil, touched[0].words.length == 0 { return true }
        let span = NSUnionRange(touched.first!.range, touched.last!.range)
        let out = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: span))
        for line in touched.reversed() {
            let cut = NSIntersectionRange(line.words, range)
            if cut.length > 0 { out.deleteCharacters(in: NSRange(location: cut.location - span.location, length: cut.length)) }
        }
        if !replacement.isEmpty {
            out.insert(NSAttributedString(string: replacement.replacingOccurrences(of: "\n", with: "\u{2028}"), attributes: [.block: first.box]),
                       at: range.location - span.location)
        }
        replace(span, with: out, select: NSRange(location: range.location + replacement.utf16.count, length: 0))
        return false
    }

    func textDidChange(_: Notification) {
        guard let view else { return }
        hideLinkCard()
        // Text an input method is still composing is left alone.
        if !view.hasMarkedText() {
            if storage.length == 0 || !storage.string.hasSuffix("\n") {
                storage.append(paragraph(RichText(), BlockBox(.init())))
                view.setSelectedRange(NSRange(location: min(view.selectedRange().location, storage.length - 1), length: 0))
            }
            render()
            updateTyping()
            updateSlash()
            if !isEditing, view.undoManager?.isUndoing != true { convertTyped() }
        }
        typed = ""
        changedByUser()
        view.changed()
    }

    func textViewDidChangeSelection(_: Notification) {
        guard let view, !isEditing else { return }
        unpick()
        hideLinkCard()
        updateTyping()
        updateSelection()
        if let slash, view.selectedRange().location <= slash.start { closeSlash() }
        view.needsDisplay = true
    }

    func updateSelection() {
        guard let view else { return }
        let selection = view.selectedRange()
        guard view.isEditable, picked == nil, linkField == nil, selection.length > 0, !view.isSelecting, view.window?.firstResponder === view else {
            if bar != nil { bar = nil }
            return
        }
        // It stays where the selection began while that is still a part of it.
        let kept = bar.flatMap { $0.anchor >= selection.location && $0.anchor <= NSMaxRange(selection) ? $0 : nil }
        let anchor = min(kept?.anchor ?? selection.location, NSMaxRange(selection) - 1)
        let rect = view.rect(of: NSRange(location: anchor, length: 1))
        let below = kept?.below ?? (rect.minY - 48 < view.visibleRect.minY)
        let new = SelectionBarState(anchor: kept?.anchor ?? anchor, below: below, x: rect.minX, y: below ? rect.maxY + 6 : rect.minY - 6)
        if new != bar { bar = new }
    }

    func textView(_: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard let view, view.isEditable, !view.hasMarkedText() else { return false }
        if var state = slash {
            switch selector {
            case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)):
                let step = selector == #selector(NSResponder.moveUp(_:)) ? -1 : 1, count = state.items.count
                state.selected = (state.selected + step + count) % count
                slash = state
                return true
            case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
                choose(state.items[state.selected])
                return true
            case #selector(NSResponder.cancelOperation(_:)), #selector(NSTextView.complete(_:)):
                closeSlash()
                return true
            default: break
            }
        }
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): return insertReturn()
        case #selector(NSResponder.insertLineBreak(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            view.insertText("\u{2028}", replacementRange: view.selectedRange())
            return true
        case #selector(NSResponder.deleteBackward(_:)): return deleteBack()
        case #selector(NSResponder.insertTab(_:)): return tab(1)
        case #selector(NSResponder.insertBacktab(_:)): return tab(-1)
        // Esc chooses the block; word completions, which it would offer, nobody asks for here.
        case #selector(NSResponder.cancelOperation(_:)), #selector(NSTextView.complete(_:)):
            pick(line(at: view.selectedRange().location, in: lines))
            return true
        default: return false
        }
    }

    func textView(_: NSTextView, clickedOnLink link: Any, at _: Int) -> Bool {
        guard let url = link as? URL ?? (link as? String).flatMap(URL.init(string:)), ["http", "https", "mailto"].contains(url.scheme) else { return true }
        NSWorkspace.shared.open(url)
        return true
    }
}

/// What a paragraph was set as: its block and where it stands.
final class SetAs: NSObject {
    let box: BlockBox
    let setting: Setting

    init(_ box: BlockBox, _ setting: Setting) {
        self.box = box
        self.setting = setting
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? SetAs else { return false }
        return other.setting == setting && other.box == box
    }

    override var hash: Int { box.hash }
}
