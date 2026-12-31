import AppKit
import QuorumCore
import SwiftUI

// Small pieces the pages share.

struct Avatar: View {
    let name: String
    let color: Color
    var size: CGFloat = 28

    var body: some View {
        Text(initials).font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(color)
            .frame(width: size, height: size)
            .background(color.opacity(0.16), in: .circle)
            .accessibilityHidden(true)
    }

    /// Vietnamese names are told apart by their last word: "Nguyễn Tuấn" → "T"; "Người nói 2" → "2".
    private var initials: String { String(name.split(separator: " ").last?.first ?? "?").uppercased() }
}

/// An AI, always with the same symbol.
struct AITile: View {
    let id: String
    var size: CGFloat = 32

    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.46, weight: .semibold)).foregroundStyle(Ink.mine)
            .frame(width: size, height: size)
            .background(Ink.mine.opacity(0.1), in: .rect(cornerRadius: size * 0.28))
            .accessibilityHidden(true)
    }

    private var symbol: String {
        switch id {
        case _ where id.hasPrefix("cohere"): "waveform"
        case _ where id.hasPrefix("whisper"): "ear"
        case _ where id.hasPrefix("tiny"): "paperplane.fill"
        case "nemotron-3", "nemotron-3-ane", "sortformer": "person.2.fill"
        case "ollama": "laptopcomputer"
        case _ where id.contains("gemini"): "sparkle"
        default: "sparkles"
        }
    }
}

struct ServiceIcon: View {
    let bundleID: String
    var size: CGFloat = 38
    var body: some View {
        if let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier?.lowercased().hasPrefix(bundleID.lowercased()) == true && $0.activationPolicy == .regular }),
           let icon = app.icon {
            Image(nsImage: icon).resizable().frame(width: size, height: size).accessibilityHidden(true)
        } else {
            Image(systemName: "video.fill").font(.system(size: size * 0.42)).foregroundStyle(.white)
                .frame(width: size * 0.86, height: size * 0.86).background(Ink.fill, in: .rect(cornerRadius: size * 0.24)).accessibilityHidden(true)
        }
    }
}

extension Binding {
    /// One element, found by its ID each time. A binding by position ends the app when a field reads it once more after its row was
    /// removed, as a field does that saves when it disappears.
    func element<E: Identifiable>(_ element: E) -> Binding<E> where Value == [E] {
        Binding<E>(get: { wrappedValue.first { $0.id == element.id } ?? element },
                   set: { new in if let i = wrappedValue.firstIndex(where: { $0.id == element.id }) { wrappedValue[i] = new } })
    }
}

/// `ForEach` over a list that can be edited, for rows that may be removed while something in them is being typed.
struct EditableRows<Element: Identifiable, Row: View>: View {
    @Binding var list: [Element]
    @ViewBuilder let row: (Binding<Element>) -> Row

    init(_ list: Binding<[Element]>, @ViewBuilder row: @escaping (Binding<Element>) -> Row) {
        _list = list
        self.row = row
    }

    var body: some View { ForEach(list) { row($list.element($0)) } }
}

/// Text that is edited where it stands, like a line in a document. It is plain text until clicked or, with the keyboard,
/// chosen and pressed, which keeps long documents light. Return saves, Escape leaves it as it was.
struct EditableText: View {
    @Binding var text: String
    var placeholder = ""
    @State private var draft: String?
    @State private var hovering = false
    @FocusState private var focused: Bool

    var body: some View {
        if let draft {
            TextField(placeholder, text: Binding(get: { draft }, set: { self.draft = $0 }), axis: .vertical)
                .textFieldStyle(.plain)
                .focused($focused)
                .onAppear { focused = true }
                .onChange(of: focused) { if !focused { commit() } }
                .onSubmit(commit)
                .onExitCommand { self.draft = nil }
                .onDisappear(perform: commit)
        } else {
            Button { draft = text } label: {
                Text(text.isEmpty ? placeholder : text)
                    .foregroundStyle(text.isEmpty ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.foreground))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .background {
                        RoundedRectangle(cornerRadius: 6).fill(.primary.opacity(hovering ? 0.05 : 0)).padding(.horizontal, -6).padding(.vertical, -3)
                    }
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .accessibilityHint(tr("Click to edit"))
        }
    }

    private func commit() {
        if let draft, draft != text { text = draft }
        draft = nil
    }
}

/// A moment in the recording; clicking plays from there.
struct TimeChip: View {
    let time: Double
    let player: Player
    /// The line it belongs to is under the pointer.
    var lit = false
    @State private var hovering = false

    var body: some View {
        Button { player.play(from: time) } label: {
            HStack(spacing: 3) {
                if hovering || lit { Image(systemName: "play.fill").font(.system(size: 7)) }
                Text(clock(time)).font(.small.weight(.medium).monospacedDigit())
            }
            .padding(.horizontal, 7).frame(minHeight: 24)
            .foregroundStyle(hovering ? .primary : Ink.quiet)
            .background(.primary.opacity(hovering ? 0.12 : lit ? 0.08 : 0.05), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(tr("Play from \(clock(time))"))
        .accessibilityLabel(tr("Play from \(clock(time))"))
    }
}

/// The "…" at the end of a line: seen when the pointer is on the line, always there for the keyboard and VoiceOver.
struct MoreMenu<Items: View>: View {
    var shown: Bool
    @ViewBuilder var items: Items
    @FocusState private var focused: Bool

    var body: some View {
        Menu { items } label: {
            Image(systemName: "ellipsis").font(.detail.weight(.semibold)).foregroundStyle(Ink.quiet).target()
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .focused($focused)
        .opacity(shown || focused ? 1 : 0)
        .accessibilityLabel(tr("More"))
    }
}
