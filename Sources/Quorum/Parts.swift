import AppKit
import QuorumCore
import SwiftUI

// Small pieces the pages share.

struct Avatar: View {
    let name: String
    let color: Color
    var size: CGFloat = 28

    var body: some View {
        Text(initials).font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(Color(nsColor: .textBackgroundColor))
            .frame(width: size, height: size)
            .background(color.gradient, in: .circle)
            .accessibilityHidden(true)
    }

    /// Vietnamese names are told apart by their last word: "Nguyễn Tuấn" → "T"; "Người nói 2" → "2".
    private var initials: String { String(name.split(separator: " ").last?.first ?? "?").uppercased() }
}

/// An AI, always with the same symbol and colour.
struct AITile: View {
    let id: String
    var size: CGFloat = 32

    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.46, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: .rect(cornerRadius: size * 0.28))
            .accessibilityHidden(true)
    }

    private var hash: UInt64 { id.utf8.reduce(14_695_981_039_346_656_037) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 } }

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

    private var color: Color {
        switch id {
        case "cohere-2": Color(red: 0.36, green: 0.31, blue: 0.91)
        case "cohere-2-compact": Color(red: 0.45, green: 0.36, blue: 0.93)
        case "cohere-2-nano", "cohere-2-nano-ane": Color(red: 0.55, green: 0.42, blue: 0.95)
        case "whisper-turbo": Color(red: 0.06, green: 0.58, blue: 0.52)
        case _ where id.hasPrefix("tiny"): Color(red: 0.13, green: 0.59, blue: 0.92)
        case "nemotron-3", "nemotron-3-ane", "sortformer": Color(red: 0.88, green: 0.48, blue: 0.12)
        case "ollama": Color(red: 0.32, green: 0.34, blue: 0.4)
        case _ where id.contains("gemini"): Color(red: 0.2, green: 0.45, blue: 0.95)
        default: Color(hue: Double(hash % 360) / 360, saturation: 0.6, brightness: 0.8)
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

struct SectionTitle: View {
    let text: String, symbol: String, color: Color
    init(_ text: String, _ symbol: String, _ color: Color) {
        self.text = text
        self.symbol = symbol
        self.color = color
    }
    var body: some View {
        Label { Text(text) } icon: { Image(systemName: symbol).foregroundStyle(color).imageScale(.medium) }
            .font(.section).labelIconToTitleSpacing(9).accessibilityAddTraits(.isHeader)
    }
}

/// Text that is edited where it stands, like a line in a document. It is plain text until clicked or, with the keyboard,
/// chosen and pressed, which keeps long documents light. Return saves, Escape leaves it as it was.
struct EditableText: View {
    @Binding var text: String
    var placeholder = ""
    /// A line that was just added opens ready to type.
    var isNew = false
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
                .onExitCommand {
                    // A new line nobody typed into must not stay behind.
                    if isNew, text.isEmpty { text = "" }
                    self.draft = nil
                }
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
            .onAppear { if isNew, text.isEmpty { draft = "" } }
            .accessibilityHint(tr("Click to edit"))
        }
    }

    private func commit() {
        // An empty line is given back even unchanged, so that who owns it can take it away.
        if let draft, draft != text || draft.isEmpty { text = draft }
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
            .foregroundStyle(hovering ? AnyShapeStyle(.white) : AnyShapeStyle(Ink.quiet))
            .background(hovering ? AnyShapeStyle(Ink.fill) : AnyShapeStyle(.primary.opacity(lit ? 0.1 : 0.06)), in: .capsule)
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

extension Binding {
    /// One element of a list. A row may be asked once more after its line was taken away; it then reads `gone` instead of
    /// reaching past the end.
    func safe<Element>(_ index: Int, _ gone: Element) -> Binding<Element> where Value == [Element] {
        Binding<Element>(get: { wrappedValue.indices.contains(index) ? wrappedValue[index] : gone },
                         set: { if wrappedValue.indices.contains(index) { wrappedValue[index] = $0 } })
    }
}
