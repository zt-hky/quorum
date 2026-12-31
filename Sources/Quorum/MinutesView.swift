import AppKit
import QuorumCore
import SwiftUI

/// The minutes as one document, written in as in Apple Notes: headings, lists, tasks with an owner and a day, quotes, tables,
/// and a '/' for more. Every line that has a moment plays it.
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
        let controller = editor ?? own, gutter: CGFloat = editable ? 30 : 0
        DocumentText(controller: controller, blocks: minutes.body, version: version, player: player, people: people, editable: editable, gutter: gutter) { blocks in
            var edited = minutes
            edited.body = blocks
            minutes = edited
        }
        .frame(height: controller.height)
        .overlay(alignment: .topLeading) {
            if let slash = controller.slash {
                SlashMenu(state: slash, choose: controller.choose)
                    .alignmentGuide(.leading) { _ in -slash.line.minX }
                    .alignmentGuide(.top) { size in slash.below ? -(slash.line.maxY + 6) : size.height - (slash.line.minY - 6) }
            }
        }
        .overlay {
            if let rect = controller.selectionRect, controller.slash == nil {
                GeometryReader { area in
                    SelectionBar(editor: controller)
                        .fixedSize()
                        .position(x: min(max(rect.midX, SelectionBar.width / 2), area.size.width - SelectionBar.width / 2), y: max(rect.minY - 26, -12))
                }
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

/// The blocks to choose from after a '/', the chosen one lit; typing narrows them down.
private struct SlashMenu: View {
    let state: SlashMenuState
    let choose: (BlockChoice) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(Array(state.choices.enumerated()), id: \.element) { i, choice in
                Button { choose(choice) } label: {
                    HStack(spacing: Space.s) {
                        Image(systemName: choice.symbol).frame(width: 20).foregroundStyle(i == state.selected ? AnyShapeStyle(.white) : AnyShapeStyle(Ink.quiet))
                        Text(choice.title)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Space.s).frame(height: 28)
                    .foregroundStyle(i == state.selected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    .background(i == state.selected ? AnyShapeStyle(Ink.fill) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 7))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(i == state.selected ? .isSelected : [])
            }
        }
        .font(.detail)
        .padding(6).frame(width: 220)
        .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: Radius.card))
        .overlay { RoundedRectangle(cornerRadius: Radius.card).strokeBorder(.primary.opacity(0.1)) }
        .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
    }
}

/// The dark bar over selected words: what Notes keeps under "Aa", one click away.
private struct SelectionBar: View {
    let editor: DocumentController
    static let width: CGFloat = 244
    @State private var formatting = false

    var body: some View {
        HStack(spacing: 2) {
            button(.bold, "bold", .bold)
            button(.italic, "italic", .italic)
            button(.underline, "underline", .underline)
            button(.strikethrough, "strikethrough", .strikethrough)
            button(.highlight, "highlighter", .highlight)
            button(.link, "link", nil)
            Button { formatting = true } label: { Text(verbatim: "Aa").font(.system(size: 13, weight: .semibold)).frame(width: 30, height: 28).contentShape(.rect) }
                .buttonStyle(.plain).help(tr("Text style")).accessibilityLabel(tr("Text style"))
                .popover(isPresented: $formatting, arrowEdge: .bottom) { FormatPopover(editor: editor) }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 6).frame(width: Self.width, height: 36)
        .background(Ink.bar, in: .rect(cornerRadius: Radius.chip))
        .overlay { RoundedRectangle(cornerRadius: Radius.chip).strokeBorder(.white.opacity(0.14)) }
        .shadow(color: .black.opacity(0.22), radius: 12, y: 5)
    }

    private func button(_ command: EditorCommand, _ symbol: String, _ style: RichText.Style?) -> some View {
        let isOn = style.map(editor.activeStyle.contains) == true
        return Button { editor.perform(command) } label: {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).frame(width: 30, height: 28)
                .background(.white.opacity(isOn ? 0.2 : 0), in: .rect(cornerRadius: 6)).contentShape(.rect)
        }
        .buttonStyle(.plain).help(command.name).accessibilityLabel(command.name).accessibilityAddTraits(isOn ? .isSelected : [])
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
        .padding(Space.s).frame(width: 232)
    }

    private func mark(_ command: EditorCommand, _ symbol: String, _ style: RichText.Style?) -> some View {
        let isOn = style.map(editor.activeStyle.contains) == true
        return Button { editor.run(command) } label: {
            Image(systemName: symbol).frame(width: 32, height: 28)
                .background(isOn ? AnyShapeStyle(Ink.mine.opacity(0.18)) : AnyShapeStyle(.primary.opacity(0.06)), in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain).help(command.name).accessibilityLabel(command.name).accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func style(_ command: EditorCommand, _ font: Font, _ kind: Minutes.Block.Kind) -> some View {
        Button { editor.run(command) } label: {
            HStack {
                Text(command.name).font(font)
                Spacer()
                if editor.activeKind == kind { Image(systemName: "checkmark").font(.detail.weight(.semibold)).foregroundStyle(Ink.mine) }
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

/// A name or an address typed in a popover.
struct NameField: View {
    @State var name: String
    var prompt = tr("Name")
    let commit: (String) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        TextField(prompt, text: $name)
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
            items([.bold, .italic, .underline, .strikethrough, .highlight, .link])
            Divider()
            items([.tick, .moveUp, .moveDown])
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
