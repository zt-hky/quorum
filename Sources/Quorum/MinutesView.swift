import AppKit
import QuorumCore
import SwiftUI

/// The minutes as one document, written in as in Notion: headings, lists, tasks with an owner and a day, quotes, tables, blocks
/// to drag by their handle, and a '/' for more. Every line that has a moment plays it.
struct MinutesView: View {
    let player: Player
    @Binding var minutes: Minutes
    /// Who was in the meeting, to choose owners from.
    var people: [Attendee] = []
    /// Off where versions are only read, side by side.
    var editable = true
    /// Says which version of which minutes this is, so that another one replaces the text.
    var version = ""
    /// The page's, for its buttons and menus.
    var editor: DocumentController?
    @State private var own = DocumentController()

    var body: some View {
        let controller = editor ?? own, gutter: CGFloat = editable ? EditorTextView.gutter : 0
        DocumentText(controller: controller, blocks: minutes.body, version: version, player: player, people: people, editable: editable, gutter: gutter) { blocks in
            var edited = minutes
            edited.body = blocks
            minutes = edited
        }
        .frame(height: controller.height)
        // Each stands where the controller found room for it, over the text and without moving it.
        .overlay {
            GeometryReader { area in
                let width = area.size.width - gutter
                ZStack(alignment: .topLeading) {
                    if let bar = controller.bar, controller.slash == nil {
                        SelectionBar(editor: controller)
                            .frame(width: SelectionBar.size.width, height: SelectionBar.size.height)
                            .offset(x: max(gutter, min(bar.x - Space.s, width - SelectionBar.size.width)), y: bar.below ? bar.y : bar.y - SelectionBar.size.height)
                    }
                    if let card = controller.linkCard {
                        LinkCardView(editor: controller, address: card.address).offset(x: card.frame.minX, y: card.frame.minY)
                    }
                    if let field = controller.linkField {
                        LinkFieldView(editor: controller, field: field).offset(x: max(gutter, min(field.origin.x, width - LinkFieldView.width)), y: field.origin.y)
                    }
                    if let slash = controller.slash {
                        SlashMenu(editor: controller, state: slash)
                            .offset(x: max(gutter, min(slash.line.minX - Space.s, width - SlashMenu.width)), y: slash.below ? slash.line.maxY + 6 : slash.line.minY - 6 - slash.height)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .padding(.horizontal, -gutter)
        .focusedSceneValue(\.minutesEditor, editable ? controller : nil)
    }
}

private struct DocumentText: NSViewRepresentable {
    let controller: DocumentController
    let blocks: [Minutes.Block]
    let version: String
    let player: Player
    let people: [Attendee]
    let editable: Bool
    let gutter: CGFloat
    let save: ([Minutes.Block]) -> Void

    func makeCoordinator() -> DocumentController { controller }

    func makeNSView(context _: Context) -> EditorTextView {
        let view = EditorTextView.make(gutter: gutter, editable: editable)
        controller.attach(view)
        return view
    }

    func updateNSView(_ view: EditorTextView, context _: Context) {
        controller.player = player
        if controller.attendees != people {
            controller.attendees = people
            view.needsDisplay = true
        }
        controller.take(blocks, key: version, save: save)
    }

    static func dismantleNSView(_ view: EditorTextView, coordinator: DocumentController) { coordinator.detach(view) }
}

/// The blocks to choose from after a '/', in two sections, each with the Markdown that does the same; typing narrows them down.
private struct SlashMenu: View {
    let editor: DocumentController
    let state: SlashMenuState
    static let width: CGFloat = 260

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    section(tr("Basic"), state.basic, from: 0)
                    section(tr("Turn into"), state.turns, from: state.basic.count)
                }
                .padding(SlashMenuState.edge)
            }
            .onChange(of: state.selected, initial: true) {
                if state.items.indices.contains(state.selected) { scroll.scrollTo(state.items[state.selected]) }
            }
        }
        .font(.detail)
        .frame(width: Self.width, height: state.height)
        .floating()
    }

    @ViewBuilder private func section(_ title: String, _ items: [SlashMenuState.Item], from: Int) -> some View {
        if !items.isEmpty {
            Text(title).font(.small).foregroundStyle(Ink.quiet)
                .padding(.horizontal, Space.s).frame(height: SlashMenuState.header, alignment: .leading)
            ForEach(Array(items.enumerated()), id: \.element) { i, item in row(item, isChosen: from + i == state.selected) }
        }
    }

    private func row(_ item: SlashMenuState.Item, isChosen: Bool) -> some View {
        Button { editor.choose(item) } label: {
            HStack(spacing: Space.s) {
                BlockName(choice: item.choice)
                Spacer(minLength: Space.s)
                Text(verbatim: item.choice.markdown).font(.small.monospaced()).foregroundStyle(Ink.quiet)
            }
            .padding(.horizontal, 6).frame(height: SlashMenuState.row)
            .background(isChosen ? Ink.chosen : .clear, in: .rect(cornerRadius: 8))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.bottom, 1)
        .id(item)
        .onContinuousHover { phase in if case .active = phase { editor.slashPoint(item) } }
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

private extension View {
    /// What floats over the text: white, a thin edge and a soft shadow.
    func floating() -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.chip, style: .continuous)
        return background(Color(nsColor: .textBackgroundColor), in: shape).clipShape(shape)
            .overlay { shape.strokeBorder(.primary.opacity(0.1)) }
            .shadow(color: .black.opacity(0.14), radius: 12, y: 4)
    }
}

/// A kind of block as it will look: a small drawing of it, and its name written the way it writes.
private struct BlockName: View {
    let choice: BlockChoice

    var body: some View {
        HStack(spacing: 10) {
            BlockPicture(choice: choice)
                .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.primary.opacity(0.12)) }
            Text(choice.title).font(font).lineLimit(1)
        }
    }

    private var font: Font {
        switch choice {
        case .title: .system(size: 17, weight: .bold)
        case .heading: .system(size: 15, weight: .semibold)
        case .subheading: .system(size: 13, weight: .semibold)
        default: .system(size: 13)
        }
    }
}

/// The block in the small: letters for headings, lines for words, with the sign that stands before them.
private struct BlockPicture: View {
    let choice: BlockChoice
    static let size = CGSize(width: 32, height: 24)

    var body: some View {
        picture.frame(width: Self.size.width, height: Self.size.height).foregroundStyle(.primary.opacity(0.75)).accessibilityHidden(true)
    }

    @ViewBuilder private var picture: some View {
        switch choice {
        case .title: Text(verbatim: "Aa").font(.system(size: 16, weight: .bold)).foregroundStyle(Ink.mine)
        case .heading: Text(verbatim: "Aa").font(.system(size: 13, weight: .semibold)).foregroundStyle(Ink.mine)
        case .subheading: Text(verbatim: "Aa").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Ink.mine)
        case .body: lines([18, 18, 11])
        case .checklist: rows { i in
                Image(systemName: i == 0 ? "checkmark.circle.fill" : "circle").font(.system(size: 7.5)).foregroundStyle(Ink.mine)
            }
        case .bulleted: rows { _ in Circle().fill(Ink.mine).frame(width: 3.5, height: 3.5) }
        case .numbered: rows { i in Text(verbatim: "\(i + 1)").font(.system(size: 7.5, weight: .semibold)).foregroundStyle(Ink.mine) }
        case .quote:
            HStack(spacing: 4) {
                Capsule().fill(Ink.mine).frame(width: 2, height: 14)
                lines([14, 9])
            }
        case .divider:
            VStack(spacing: 4) {
                line(16).opacity(0.5)
                Rectangle().fill(Ink.mine).frame(width: 22, height: 1.5)
                line(16).opacity(0.5)
            }
        case .table: Image(systemName: "tablecells").font(.system(size: 14, weight: .light)).foregroundStyle(Ink.mine)
        }
    }

    private func line(_ width: CGFloat) -> some View { Capsule().frame(width: width, height: 1.5).opacity(0.55) }

    private func lines(_ widths: [CGFloat]) -> some View {
        VStack(alignment: .leading, spacing: 3) { ForEach(widths.indices, id: \.self) { line(widths[$0]) } }
    }

    private func rows(@ViewBuilder _ sign: @escaping (Int) -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(0..<2) { i in
                HStack(spacing: 3) {
                    sign(i).frame(width: 7, height: 7)
                    line(12)
                }
            }
        }
    }
}

/// What the line can be turned into, each as it will look.
struct TurnIntoMenu: View {
    let kind: Minutes.Block.Kind?
    let turn: (Minutes.Block.Kind) -> Void
    @State private var pointed: BlockChoice?

    var body: some View {
        VStack(spacing: 1) {
            ForEach(BlockChoice.texts) { choice in
                let isOn = choice.kind == kind
                Button { turn(choice.kind) } label: {
                    HStack(spacing: Space.s) {
                        BlockName(choice: choice)
                        Spacer(minLength: Space.s)
                        if isOn { Image(systemName: "checkmark").font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.mine) }
                    }
                    .padding(.horizontal, 6).frame(height: 34)
                    .background(pointed == choice ? Ink.chosen : isOn ? Ink.hover : .clear, in: .rect(cornerRadius: 8))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .onHover { if $0 { pointed = choice } else if pointed == choice { pointed = nil } }
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(6).frame(width: 230)
    }
}

/// The bar over selected words: what the line is, and the styles of the words.
private struct SelectionBar: View {
    let editor: DocumentController
    static let size = CGSize(width: 384, height: 38)
    @State private var isTurning = false

    var body: some View {
        HStack(spacing: 2) {
            turnInto
            Divider().frame(height: 18).padding(.horizontal, 3)
            button(.bold, "bold", .bold)
            button(.italic, "italic", .italic)
            button(.underline, "underline", .underline)
            button(.strikethrough, "strikethrough", .strikethrough)
            button(.highlight, "highlighter", .highlight)
            button(.code, "chevron.left.forwardslash.chevron.right", .code)
            button(.link, "link", nil)
        }
        .padding(.horizontal, 5).frame(width: Self.size.width, height: Self.size.height)
        .floating()
    }

    @ViewBuilder private var turnInto: some View {
        let kind = editor.activeKind, choice = BlockChoice.allCases.first { $0.kind == kind }
        Button { isTurning.toggle() } label: {
            HStack(spacing: Space.xs) {
                if let choice { BlockPicture(choice: choice) }
                Text(choice?.title ?? "").font(.system(size: 13)).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .medium)).foregroundStyle(Ink.quiet)
            }
            .padding(.trailing, Space.s).frame(width: 138, height: 28)
        }
        .buttonStyle(HoverButton())
        .popover(isPresented: $isTurning, arrowEdge: .bottom) {
            TurnIntoMenu(kind: kind) { new in
                isTurning = false
                editor.turn(into: new)
            }
        }
        .disabled(kind == .table)
        .help(tr("Turn into")).accessibilityLabel(tr("Turn into")).accessibilityValue(choice?.title ?? "")
    }

    private func button(_ command: EditorCommand, _ symbol: String, _ style: RichText.Style?) -> some View {
        let isOn = style.map(editor.activeStyle.contains) == true
        return Button { editor.perform(command) } label: {
            Image(systemName: symbol).font(.system(size: command == .code ? 13 : 15, weight: .regular)).foregroundStyle(isOn ? Ink.mine : .primary).frame(width: 30, height: 28)
                .background(isOn ? Ink.chosen : .clear, in: .rect(cornerRadius: 7)).contentShape(.rect)
        }
        .buttonStyle(HoverButton()).help(command.name).accessibilityLabel(command.name).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// The card under a link the pointer rests on.
struct LinkCardView: View {
    let editor: DocumentController
    let address: String
    static let size = CGSize(width: 260, height: 56)

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(verbatim: address).font(.small).foregroundStyle(Ink.quiet).lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, 6)
            HStack(spacing: 2) {
                action(tr("Open")) { editor.openLink(address) }
                action(tr("Copy"), editor.copyLink)
                action(tr("Edit"), editor.editLinkCard)
                action(tr("Remove link"), editor.removeLink)
            }
        }
        .padding(4).frame(width: Self.size.width, height: Self.size.height, alignment: .leading)
        .floating()
        .onHover { if $0 { editor.stayOnLinkCard() } else { editor.leaveLinkCard() } }
    }

    private func action(_ title: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Text(title).font(.detail).lineLimit(1).padding(.horizontal, 6).target() }
            .buttonStyle(HoverButton())
    }
}

/// Grey behind it while the pointer is on it.
private struct HoverButton: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(.rect)
            .background(configuration.isPressed ? Ink.chosen : isHovered ? Ink.hover : .clear, in: .rect(cornerRadius: 7))
            .onHover { isHovered = $0 }
    }
}

/// Where a link's address is typed, and its words when they are there to change: Return sets them, an empty address unlinks.
private struct LinkFieldView: View {
    let editor: DocumentController
    let field: LinkFieldState
    static let width: CGFloat = 280
    @State private var address: String
    @State private var text: String
    @FocusState private var focus: Field?
    private enum Field { case text, address }

    init(editor: DocumentController, field: LinkFieldState) {
        self.editor = editor
        self.field = field
        _address = State(initialValue: field.address)
        _text = State(initialValue: field.text ?? "")
    }

    var body: some View {
        VStack(spacing: Space.s) {
            if field.text != nil {
                TextField(tr("Text"), text: $text).focused($focus, equals: .text)
            }
            TextField(tr("Link address"), text: $address).focused($focus, equals: .address)
        }
        .textFieldStyle(.roundedBorder).font(.detail)
        .onSubmit { editor.commitLink(address, text: field.text == nil ? nil : text) }
        .onExitCommand(perform: editor.closeLinkField)
        .padding(Space.s).frame(width: Self.width)
        .floating()
        .onAppear { focus = .address }
    }
}

/// A name typed in a popover.
struct NameField: View {
    @State var name: String
    let commit: (String) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        TextField(tr("Name"), text: $name)
            .textFieldStyle(.roundedBorder).focused($focused).onSubmit { commit(name) }
            .frame(width: 240).padding(Space.m)
            .onAppear { focused = true }
    }
}

/// By when: a day from the calendar, or words such as "before the freeze".
struct DueEditor: View {
    @State var action: Minutes.Action
    let change: (Minutes.Action) -> Void
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            DatePicker(tr("Date"), selection: Binding(get: { action.day ?? .now }, set: { action.day = $0 }), displayedComponents: .date)
                .datePickerStyle(.graphical).labelsHidden()
            TextField(tr("Or in words"), text: Binding(get: { action.due ?? "" }, set: { text in
                // Words of the user's own say no day a reminder could use.
                action.due = text.isEmpty ? nil : text
                action.dueDate = nil
            })).textFieldStyle(.roundedBorder).onSubmit(done)
            HStack {
                Button(tr("No date")) {
                    action.day = nil
                    done()
                }
                Spacer()
                Button(tr("Done"), action: done).keyboardShortcut(.defaultAction)
            }
        }
        .padding(Space.l).frame(width: 260)
        .onChange(of: action) { change(action) }
    }
}

extension FocusedValues {
    private struct EditorKey: FocusedValueKey { typealias Value = DocumentController }
    var minutesEditor: DocumentController? {
        get { self[EditorKey.self] }
        set { self[EditorKey.self] = newValue }
    }
}

/// The Format menu, for the minutes being written in.
struct FormatCommands: Commands {
    let model: AppModel
    @FocusedValue(\.minutesEditor) private var editor

    var body: some Commands {
        // Read here, so that the menu changes with the language.
        let _ = model.settings.appLanguage
        CommandMenu(tr("Format")) {
            items([.title, .heading, .subheading, .body])
            Divider()
            items([.checklist, .bulleted, .numbered, .table])
            Divider()
            items([.bold, .italic, .underline, .strikethrough, .code, .highlight, .link])
            Divider()
            items([.tick, .duplicate, .moveUp, .moveDown])
            Divider()
            items([.pastePlain, .find])
        }
    }

    private func items(_ commands: [EditorCommand]) -> some View {
        ForEach(commands, id: \.self) { command in
            Button(command.name) { editor?.perform(command) }
                .keyboardShortcut(command.keyboardShortcut)
                .disabled(editor?.isFocused != true)
        }
    }
}

private extension EditorCommand {
    /// The shortcut as SwiftUI says it, to show it in the menu.
    var keyboardShortcut: KeyboardShortcut? {
        guard let shortcut else { return nil }
        let key: KeyEquivalent = self == .moveUp ? .upArrow : self == .moveDown ? .downArrow : KeyEquivalent(shortcut.key)
        var modifiers: SwiftUI.EventModifiers = []
        if shortcut.modifiers.contains(.command) { modifiers.insert(.command) }
        if shortcut.modifiers.contains(.shift) { modifiers.insert(.shift) }
        if shortcut.modifiers.contains(.option) { modifiers.insert(.option) }
        if shortcut.modifiers.contains(.control) { modifiers.insert(.control) }
        return KeyboardShortcut(key, modifiers: modifiers)
    }
}
