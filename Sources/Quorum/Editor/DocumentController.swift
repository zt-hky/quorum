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
        case .body: tr("Body")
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

    /// Words typed after '/' that find it, besides its own name: the English ones work in every language.
    var words: String { "\(title) \(kind.rawValue) \(self == .checklist ? "todo" : self == .body ? "text" : "")" }
}

/// What can be done to the text by key, by menu and by button.
enum EditorCommand: CaseIterable {
    case title, heading, subheading, body, checklist, bulleted, numbered, table, bold, italic, underline, strikethrough, highlight, link, tick,
         moveUp, moveDown, find, pastePlain

    var name: String {
        switch self {
        case .title: tr("Title")
        case .heading: tr("Heading")
        case .subheading: tr("Subheading")
        case .body: tr("Body")
        case .checklist: tr("Checklist")
        case .bulleted: tr("Bulleted list")
        case .numbered: tr("Numbered list")
        case .table: tr("Table")
        case .bold: tr("Bold")
        case .italic: tr("Italic")
        case .underline: tr("Underline")
        case .strikethrough: tr("Strikethrough")
        case .highlight: tr("Highlight")
        case .link: tr("Add link…")
        case .tick: tr("Tick the task")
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
        case .link: ("k", .command)
        case .tick: ("u", [.command, .shift])
        case .moveUp: (Character(UnicodeScalar(NSUpArrowFunctionKey)!), [.command, .control])
        case .moveDown: (Character(UnicodeScalar(NSDownArrowFunctionKey)!), [.command, .control])
        case .find: ("f", [.command, .option])
        case .pastePlain: ("v", [.command, .option, .shift])
        case .strikethrough, .highlight: nil
        }
    }

    /// The command a key press asks for. ⇧⌘8 is the third of the list keys and makes a checklist too.
    static func of(_ event: NSEvent) -> EditorCommand? {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard modifiers.contains(.command) else { return nil }
        // With Shift a digit key types a sign, so digits are known by their place.
        let digits: [UInt16: Character] = [26: "7", 28: "8", 25: "9"]
        let typed = digits[event.keyCode] ?? event.charactersIgnoringModifiers?.lowercased().first
        if modifiers == [.command, .shift], typed == "8" { return .checklist }
        return allCases.first { $0.shortcut.map { $0.key == typed && $0.modifiers == modifiers } == true }
    }
}

/// The '/' menu while it is open.
struct SlashMenuState: Equatable {
    /// Where the paragraph with the '/' begins.
    var start: Int
    var query = ""
    var selected = 0
    /// The line it belongs to, in the view's own coordinates.
    var line: CGRect = .zero
    /// Whether there is room under the line, else the menu goes above it.
    var below = true

    var choices: [BlockChoice] {
        query.isEmpty ? BlockChoice.allCases : BlockChoice.allCases.filter { $0.words.localizedStandardContains(query) }
    }
}

/// The document of the minutes while it is open: what the user does to it, and when it is saved.
@MainActor @Observable
final class DocumentController: NSObject {
    // What the views around the text show.
    private(set) var height: CGFloat = 60
    private(set) var isFocused = false
    private(set) var slash: SlashMenuState?
    /// Around the selected words, for the bar over them.
    private(set) var selectionRect: CGRect?
    private(set) var activeStyle: RichText.Style = []
    private(set) var activeKind: Minutes.Block.Kind?

    @ObservationIgnored weak var view: EditorTextView?
    @ObservationIgnored var attendees: [Attendee] = []
    @ObservationIgnored var player: Player?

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
        (slash, selectionRect, isFocused) = (nil, nil, false)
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
        self.save = save
        guard blocks != incoming, blocks != saved else { return }
        let old = incoming
        incoming = blocks
        if isDirty || view?.hasMarkedText() == true {
            // What is being typed stays; ticks set elsewhere come along.
            takeTicks(blocks, since: old)
        } else {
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
        (slash, selectionRect) = (nil, nil)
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
        if !focus {
            selectionRect = nil
            slash = nil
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

    /// The paragraphs the selection touches.
    private func selected(_ lines: [Line]) -> ClosedRange<Int> {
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
        case .highlight: toggle(.highlight)
        case .link: view.editLink()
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
            guard block.kind != kind else { return }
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
        let selection = view.selectedRange()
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
        replace(selection, with: part, select: selection)
        updateTyping()
    }

    /// The link of the selection, to be changed.
    var currentLink: String? {
        guard let view, storage.length > 0 else { return nil }
        return storage.attribute(.linkTarget, at: min(view.selectedRange().location, storage.length - 1), effectiveRange: nil) as? String
    }

    /// Links the selected words, or writes the address itself where nothing is selected; an empty address takes the link away.
    func setLink(_ address: String, on selection: NSRange) {
        guard view != nil, NSMaxRange(selection) < storage.length else { return }
        var address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !address.isEmpty, !address.contains(":") { address = "https://" + address }
        let part: NSMutableAttributedString
        if selection.length == 0 {
            guard !address.isEmpty, let typing = view?.typingAttributes else { return }
            part = NSMutableAttributedString(string: address, attributes: typing)
        } else {
            part = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: selection))
        }
        let all = NSRange(location: 0, length: part.length)
        part.removeAttribute(.link, range: all)
        if address.isEmpty { part.removeAttribute(.linkTarget, range: all) } else { part.addAttribute(.linkTarget, value: address, range: all) }
        replace(selection, with: part, select: NSRange(location: selection.location, length: part.length))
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

    /// One place up (-1) or down (1): the selected paragraphs, a table as a whole.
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

    /// Takes paragraphs to stand before the one at `target`; the caret keeps its place in them.
    func move(_ span: ClosedRange<Int>, before target: Int) {
        let lines = lines
        guard let view, target < span.lowerBound || target > span.upperBound + 1 else { return }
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
        replace(whole, with: out, select: NSRange(location: (up ? whole.location : whole.location + other.length) + inside, length: selection.length),
                name: tr("Move"))
    }

    func delete(unit index: Int) {
        let lines = lines
        guard lines.indices.contains(index) else { return }
        let span = unit(at: index, in: lines)
        if span.count == lines.count {
            replace(NSRange(location: 0, length: storage.length), with: paragraphs([.init()]), select: NSRange())
            return
        }
        var range = range(of: span, in: lines)
        var out = NSAttributedString()
        // The last paragraph leaves a place to write when what is before it has none.
        if span.upperBound == lines.count - 1, span.lowerBound > 0, lines[span.lowerBound - 1].cell != nil || lines[span.lowerBound - 1].block.kind == .divider {
            out = paragraph(RichText(), BlockBox(.init()))
        }
        range.length = min(range.length, storage.length - range.location)
        replace(range, with: out, select: NSRange(location: max(range.location - (NSMaxRange(range) >= storage.length ? 1 : 0), 0), length: 0), name: tr("Delete"))
    }

    func duplicate(unit index: Int) {
        let lines = lines
        guard lines.indices.contains(index) else { return }
        let span = unit(at: index, in: lines)
        var blocks = storage.blocks(Array(lines[span]))
        blocks += blocks
        put(blocks, over: span, caret: startOfWords(span.upperBound + 1), name: tr("Duplicate"))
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
        if line.block.kind.isList {
            indent(step)
            return true
        }
        if step < 0 {
            indent(step)
            return true
        }
        return false
    }

    // MARK: Markdown and '/'

    /// Signs typed at the start of a line turn it into what they stand for, as in Notion.
    private func convertTyped() {
        guard let view, typed == " " || typed == "-", !view.hasMarkedText() else { return }
        let selection = view.selectedRange()
        let lines = lines, index = line(at: selection.location, in: lines), line = lines[index]
        guard line.cell == nil, selection.length == 0 else { return }
        let prefix = (storage.string as NSString).substring(with: NSRange(location: line.range.location, length: selection.location - line.range.location))
        var block: Minutes.Block?
        if typed == " " {
            switch (line.block.kind, prefix) {
            case (.paragraph, "- "), (.paragraph, "* "), (.paragraph, "• "): block = .init(.bullet, indent: line.block.indent)
            case (.paragraph, "1. "), (.paragraph, "1) "): block = .init(.numbered, indent: line.block.indent)
            case (.paragraph, "[] "), (.paragraph, "[ ] "), (.bullet, "[] "), (.bullet, "[ ] "): block = .init(.task, indent: line.block.indent)
            case (.paragraph, "[x] "): block = .init(.task, indent: line.block.indent, done: true)
            case (.paragraph, "# "): block = .init(.heading)
            case (.paragraph, "## "): block = .init(.subheading)
            case (.paragraph, "> "): block = .init(.quote)
            default: break
            }
        } else if line.block.kind == .paragraph, prefix == "---", line.words.length == 3 {
            block = .init(.divider)
        }
        guard var block else { return }
        block.t = line.block.t
        // Undo then gives back what was typed.
        view.breakUndoCoalescing()
        Task { @MainActor in
            let now = self.lines
            guard now.indices.contains(index), now[index].range == line.range, self.view === view else { return }
            let rest = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: now[index].range))
            rest.deleteCharacters(in: NSRange(location: 0, length: prefix.utf16.count))
            rest.addAttribute(.block, value: BlockBox(block), range: NSRange(location: 0, length: rest.length))
            var caret = now[index].range.location
            if block.kind == .divider {
                rest.append(paragraph(RichText(), BlockBox(.init())))
                caret += 1
            }
            replace(now[index].range, with: rest, select: NSRange(location: caret, length: 0))
        }
    }

    private func updateSlash() {
        guard let view else { return }
        let selection = view.selectedRange()
        guard !view.hasMarkedText(), storage.length > 0 else { return }
        let lines = lines, index = line(at: selection.location, in: lines), line = lines[index]
        let text = (storage.string as NSString).substring(with: line.words)
        guard line.cell == nil, line.block.kind != .divider, text.hasPrefix("/"), selection.location > line.range.location else {
            if slash != nil { slash = nil }
            return
        }
        // Only a '/' just typed opens it; one that was there already stays text.
        guard var state = slash?.start == line.range.location ? slash : typed == "/" && text == "/" ? SlashMenuState(start: line.range.location) : nil else {
            if slash != nil { slash = nil }
            return
        }
        let query = String(text.dropFirst())
        if query != state.query { (state.query, state.selected) = (query, 0) }
        // Where the line is once the text has followed the caret there.
        view.scrollRangeToVisible(selection)
        state.line = view.lineRect(line)
        // The player lies over the last part of what is visible.
        state.below = view.visibleRect.maxY - state.line.maxY > 420
        let new = state.choices.isEmpty ? nil : state
        if slash != new { slash = new }
    }

    func closeSlash() { slash = nil }

    /// Replaces the '/' and what was typed after it by the block.
    func choose(_ choice: BlockChoice) {
        guard let slash else { return }
        self.slash = nil
        let lines = lines, index = line(at: slash.start, in: lines)
        let old = lines[index].block
        var block = Minutes.Block(choice.kind, indent: choice.kind.isList ? old.indent : 0, t: old.t)
        var blocks: [Minutes.Block]
        var caret = index
        switch choice {
        case .table:
            block = .table(Array(repeating: [RichText(), RichText()], count: 2))
            blocks = [block]
            if index + 1 >= lines.count || lines[index + 1].cell != nil { blocks.append(.init()) }
        case .divider:
            blocks = [block, .init()]
            caret += 1
        default:
            blocks = [block]
        }
        put(blocks, over: index...index, caret: startOfWords(caret), name: choice.title)
        view?.window?.makeFirstResponder(view)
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
        insert(blocks, plain: plain)
        return true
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
        updateTyping()
        updateSelection()
        if let slash, view.selectedRange().location <= slash.start { self.slash = nil }
        view.needsDisplay = true
    }

    func updateSelection() {
        guard let view else { return }
        let selection = view.selectedRange()
        let rect = view.isEditable && selection.length > 0 && !view.isSelecting && view.window?.firstResponder === view ? view.rect(of: selection) : nil
        if rect != selectionRect { selectionRect = rect }
    }

    func textView(_: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard let view, view.isEditable, !view.hasMarkedText() else { return false }
        if var state = slash {
            switch selector {
            case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)):
                let step = selector == #selector(NSResponder.moveUp(_:)) ? -1 : 1, count = state.choices.count
                state.selected = (state.selected + step + count) % count
                slash = state
                return true
            case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertTab(_:)):
                choose(state.choices[state.selected])
                return true
            case #selector(NSResponder.cancelOperation(_:)), #selector(NSTextView.complete(_:)):
                slash = nil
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
        // Escape would offer word completions, which nobody asks for here.
        case #selector(NSResponder.cancelOperation(_:)), #selector(NSTextView.complete(_:)):
            selectionRect = nil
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
