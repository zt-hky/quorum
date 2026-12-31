import AppKit
import SwiftUI

/// What macOS 14 and 15 do not have, each with what stands in for it there. Everything else in the app is the same on every macOS it runs on.
extension View {
    /// Glass, and before macOS 26 a plain card with a shadow: a blur of the window alone would leave the words unreadable over other apps.
    @ViewBuilder func glass(in shape: some Shape) -> some View {
        if #available(macOS 26, *) { glassEffect(.regular, in: shape) } else {
            background(Color(nsColor: .windowBackgroundColor), in: shape).shadow(color: .black.opacity(0.25), radius: 7, y: 2)
        }
    }

    /// The space between the symbol and the words of a label.
    @ViewBuilder func labelGap(_ width: CGFloat) -> some View {
        if #available(macOS 26, *) { labelIconToTitleSpacing(width) } else { labelStyle(SpacedLabel(gap: width)) }
    }

    /// The page goes up to the edge of the window and fades out below the buttons there. Before macOS 26 nothing fades, so the bar keeps
    /// its own background.
    @ViewBuilder func clearToolbar() -> some View {
        if #available(macOS 26, *) { toolbarBackgroundVisibility(.hidden, for: .windowToolbar) } else { self }
    }

    /// The page itself begins with the title. macOS 14 shows it in the bar as well.
    @ViewBuilder func withoutBarTitle() -> some View {
        if #available(macOS 15, *) { toolbar(removing: .title) } else { self }
    }

    @ViewBuilder func fadingTop() -> some View {
        if #available(macOS 26, *) { scrollEdgeEffectStyle(.soft, for: .top) } else { self }
    }

    @ViewBuilder func bottomBar(@ViewBuilder _ bar: () -> some View) -> some View {
        if #available(macOS 26, *) { safeAreaBar(edge: .bottom, content: bar) } else {
            safeAreaInset(edge: .bottom, spacing: 0) { bar().background(.bar) }
        }
    }

    /// Glass that gives way under the pointer, for a button of its own shape.
    @ViewBuilder func glassToPress(in shape: some Shape) -> some View {
        if #available(macOS 26, *) { glassEffect(.regular.interactive(), in: shape) } else { background(.primary.opacity(0.07), in: shape) }
    }

    @ViewBuilder func prominentButton() -> some View {
        if #available(macOS 26, *) { buttonStyle(.glassProminent) } else { buttonStyle(.borderedProminent) }
    }

    @ViewBuilder func glassButton() -> some View {
        if #available(macOS 26, *) { buttonStyle(.glass) } else { buttonStyle(.bordered) }
    }

    /// The first click works in a window that is not active. On macOS 14 `FloatingPanel` sees to it.
    @ViewBuilder func takesFirstClick() -> some View {
        if #available(macOS 15, *) { allowsWindowActivationEvents(true) } else { self }
    }

    /// The pointer for changing a height by an edge.
    @ViewBuilder func resizePointer(top: Bool) -> some View {
        if #available(macOS 15, *) { pointerStyle(.frameResize(position: top ? .top : .bottom)) } else {
            onContinuousHover { phase in
                if case .active = phase { NSCursor.resizeUpDown.set() } else { NSCursor.arrow.set() }
            }
        }
    }
}

private struct SpacedLabel: LabelStyle {
    let gap: CGFloat
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: gap) {
            configuration.icon
            configuration.title
        }
    }
}

/// Text to edit that tells where the cursor or the selection is. SwiftUI says so from macOS 15 on, before that the text view of AppKit.
struct CursorText: View {
    enum Kind {
        /// Has a height of its own and scrolls.
        case editor
        /// Grows with its lines, and Return ends it.
        case field
    }
    let kind: Kind
    @Binding var text: String
    @Binding var cursor: Range<String.Index>?

    var body: some View {
        if #available(macOS 15, *) { Selecting(kind: kind, text: $text, cursor: $cursor) } else {
            Group {
                switch kind {
                case .editor: TextEditor(text: $text)
                case .field: TextField("", text: $text, axis: .vertical)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSTextView.didChangeSelectionNotification)) { note in
                guard let view = note.object as? NSTextView else { return }
                // While somebody types, the cursor moves before the text of this view follows.
                Task { @MainActor in
                    if view.window?.firstResponder === view, view.string == text { cursor = Range(view.selectedRange(), in: text) }
                }
            }
        }
    }

    @available(macOS 15, *)
    private struct Selecting: View {
        let kind: Kind
        @Binding var text: String
        @Binding var cursor: Range<String.Index>?
        @State private var selection: TextSelection?

        var body: some View {
            Group {
                switch kind {
                case .editor: TextEditor(text: $text, selection: $selection)
                case .field: TextField("", text: $text, selection: $selection, axis: .vertical)
                }
            }
            .onChange(of: selection) { if case .selection(let range)? = selection?.indices { cursor = range } else { cursor = nil } }
            // The text was changed from outside, where the old places mean nothing.
            .onChange(of: cursor) { if cursor == nil { selection = nil } }
        }
    }
}

/// An editor whose cursor goes to the end of the text whenever `jumps` changes.
struct JumpingEditor: View {
    @Binding var text: String
    let jumps: Int

    var body: some View {
        if #available(macOS 15, *) { Jumping(text: $text, jumps: jumps) } else {
            TextEditor(text: $text).onChange(of: jumps) {
                // By then the editor has the keyboard.
                Task { @MainActor in NSApp.sendAction(#selector(NSResponder.moveToEndOfDocument(_:)), to: nil, from: nil) }
            }
        }
    }

    @available(macOS 15, *)
    private struct Jumping: View {
        @Binding var text: String
        let jumps: Int
        @State private var selection: TextSelection?

        var body: some View {
            TextEditor(text: $text, selection: $selection).onChange(of: jumps) { selection = TextSelection(insertionPoint: text.endIndex) }
        }
    }
}
