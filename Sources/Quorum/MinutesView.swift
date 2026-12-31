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
    static let width: CGFloat = 240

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
                Image(systemName: item.choice.symbol).frame(width: 20).foregroundStyle(Ink.quiet)
                Text(item.choice.title)
                Spacer(minLength: Space.s)
                Text(verbatim: item.choice.markdown).font(.small.monospaced()).foregroundStyle(Ink.quiet)
            }
            .padding(.horizontal, Space.s).frame(height: SlashMenuState.row)
            .background(isChosen ? Ink.chosen : .clear, in: .rect(cornerRadius: 6))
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

/// The bar over selected words: what the line is, and the styles of the words.
private struct SelectionBar: View {
    let editor: DocumentController
    static let size = CGSize(width: 300, height: 30)

    var body: some View {
        HStack(spacing: 2) {
            turnInto
            Divider().frame(height: 16).padding(.horizontal, 2)
            button(.bold, "bold", .bold)
            button(.italic, "italic", .italic)
            button(.underline, "underline", .underline)
            button(.strikethrough, "strikethrough", .strikethrough)
            button(.code, "chevron.left.forwardslash.chevron.right", .code)
            button(.link, "link", nil)
            button(.highlight, "highlighter", .highlight)
        }
        .padding(.horizontal, Space.xs).frame(width: Self.size.width, height: Self.size.height)
        .floating()
    }

    private var turnInto: some View {
        let kind = editor.activeKind
        let title = BlockChoice.allCases.first { $0.kind == kind }?.title ?? ""
        return Menu {
            ForEach(BlockChoice.texts) { choice in
                Toggle(isOn: Binding(get: { kind == choice.kind }, set: { _ in editor.turn(into: choice.kind) })) { Label(choice.title, systemImage: choice.symbol) }
            }
        } label: {
            HStack(spacing: Space.xs) {
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(Ink.quiet)
            }
            .font(.detail).padding(.horizontal, 6).frame(width: 84, height: 24).contentShape(.rect)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .frame(width: 84)
        .disabled(kind == .table)
        .help(tr("Turn into")).accessibilityLabel(tr("Turn into"))
    }

    private func button(_ command: EditorCommand, _ symbol: String, _ style: RichText.Style?) -> some View {
        let isOn = style.map(editor.activeStyle.contains) == true
        return Button { editor.perform(command) } label: {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).frame(width: 26, height: 24)
                .background(isOn ? Ink.chosen : .clear, in: .rect(cornerRadius: 6)).contentShape(.rect)
        }
        .buttonStyle(.plain).help(command.name).accessibilityLabel(command.name).accessibilityAddTraits(isOn ? .isSelected : [])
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
            .background(configuration.isPressed ? Ink.chosen : isHovered ? Ink.hover : .clear, in: .rect(cornerRadius: 6))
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

/// Styles, marks and lists, as Notes has them under "Aa".
struct FormatPopover: View {
    let editor: DocumentController

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                mark(.bold, "bold", .bold)
                mark(.italic, "italic", .italic)
                mark(.underline, "underline", .underline)
                mark(.strikethrough, "strikethrough", .strikethrough)
                mark(.code, "chevron.left.forwardslash.chevron.right", .code)
                mark(.highlight, "highlighter", .highlight)
                mark(.link, "link", nil)
            }
            .padding(.bottom, Space.xs)
            Divider()
            style(.title, Font.title.weight(.bold), .title)
            style(.heading, Font.title2.weight(.bold), .heading)
            style(.subheading, Font.title3.weight(.semibold), .subheading)
            style(.body, Font.body, .paragraph)
            Divider()
            style(.checklist, .body, .task)
            style(.bulleted, .body, .bullet)
            style(.numbered, .body, .numbered)
        }
        .padding(Space.s).frame(width: 264)
    }

    private func mark(_ command: EditorCommand, _ symbol: String, _ style: RichText.Style?) -> some View {
        let isOn = style.map(editor.activeStyle.contains) == true
        return Button { editor.run(command) } label: {
            Image(systemName: symbol).frame(width: 32, height: 28)
                .background(Color.primary.opacity(isOn ? 0.14 : 0.05), in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain).help(command.name).accessibilityLabel(command.name).accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func style(_ command: EditorCommand, _ font: Font, _ kind: Minutes.Block.Kind) -> some View {
        Button { editor.run(command) } label: {
            HStack {
                Text(command.name).font(font)
                Spacer()
                if editor.activeKind == kind { Image(systemName: "checkmark").font(.detail.weight(.semibold)) }
            }
            .padding(.horizontal, Space.s).frame(minHeight: 28).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(editor.activeKind == kind ? .isSelected : [])
    }
}

/// The buttons of the minutes in the toolbar, as in Notes: styles, a checklist, a table.
struct FormatTools: View {
    let editor: DocumentController
    @State private var formatting = false

    var body: some View {
        Button { formatting = true } label: { Label(tr("Text style"), systemImage: "textformat") }
            .help(tr("Text style"))
            .popover(isPresented: $formatting, arrowEdge: .bottom) { FormatPopover(editor: editor) }
        Button { editor.run(.checklist) } label: { Label(tr("Checklist"), systemImage: "checklist") }.help(tr("Checklist"))
        Button { editor.run(.table) } label: { Label(tr("Table"), systemImage: "tablecells") }.help(tr("Table"))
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
