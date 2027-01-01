import QuorumCore
import SwiftUI

/// How this meeting's minutes are to be written: a tile to pick, room to say what they must do, and the button that writes them.
struct WriteSheet: View {
    let meeting: Meeting
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var size
    /// Nil until the user picks one, so that a meeting keeps following the settings.
    @State private var choice: MinutesChoice?
    @State private var request: String
    /// The name under which the typed prompt is saved; nil when nobody is asked.
    @State private var name: String?

    init(meeting: Meeting) {
        self.meeting = meeting
        _request = State(initialValue: meeting.request ?? "")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ChoiceTiles(choices: [.open] + MinutesKind.guessed.map(MinutesChoice.kind) + model.settings.prompts(for: meeting).map(MinutesChoice.prompt),
                            chosen: choice ?? model.settings.choice(for: meeting), choose: { choice = $0 }, more: { more })
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $request).scrollContentBackground(.hidden).padding(8).frame(minHeight: 140)
                    if request.isEmpty {
                        // Where the cursor of the editor stands.
                        Text(tr("What must these minutes do? e.g. Put the budget first")).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 13).padding(.vertical, 16).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                    .background(.primary.opacity(0.05), in: .rect(cornerRadius: 14))
                    .accessibilityLabel(tr("Prompt for this meeting"))
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) { write }
        // Very large text leaves half a screen no room.
        .presentationDetents(size.isAccessibilitySize ? [.large] : [.medium, .large])
        .presentationDragIndicator(.visible)
        .onDisappear(perform: keep)
        .alert(tr("Name"), isPresented: .init(get: { name != nil }, set: { if !$0 { name = nil } })) {
            TextField(tr("Name"), text: .init(get: { name ?? "" }, set: { name = $0 }))
            Button(tr("Save")) {
                add(MinutesPrompt(name: (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines), text: typed))
                request = ""
            }
            Button(tr("Cancel"), role: .cancel) {}
        }
    }

    /// Ready-made prompts, and the typed one to use again.
    private var more: some View {
        Menu {
            if !typed.isEmpty {
                Button(tr("Save as prompt…"), systemImage: "square.and.arrow.down") { name = "" }
                Divider()
            }
            ForEach(PromptStarter.allCases.filter { starter in !model.settings.prompts.contains { $0.name == starter.name } }, id: \.self) { starter in
                Button(starter.name) { add(MinutesPrompt(name: starter.name, text: starter.text)) }
            }
        } label: { ChoiceTile(symbol: "plus", name: tr("New prompt"), isChosen: false) }
            .buttonStyle(.plain)
    }

    private func add(_ prompt: MinutesPrompt) {
        withMotion {
            model.settings.save(prompt)
            choice = .prompt(prompt)
        }
    }

    private var typed: String { request.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var write: some View {
        VStack(spacing: 8) {
            if model.writer == nil {
                Text(tr("Choose who writes the minutes")).font(.footnote).foregroundStyle(Ink.warning).multilineTextAlignment(.center)
            }
            Button {
                keep()
                model.process(meeting.id, write: true)
                dismiss()
            } label: {
                Label(meeting.minutesID == nil ? tr("Write minutes") : tr("Write the minutes again"), systemImage: "sparkles")
                    .font(.headline).multilineTextAlignment(.center).frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.glassProminent).controlSize(.large).tint(Ink.fill).dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .disabled(model.writer == nil || model.jobs[meeting.id] != nil)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private func keep() {
        model.update(meeting.id) {
            if let choice { $0.choose(choice) }
            $0.request = typed.isEmpty ? nil : typed
        }
    }
}

/// Ways to write minutes as tiles, a symbol with a short name below; with very large text as rows, where a name has the whole width.
struct ChoiceTiles<More: View>: View {
    let choices: [MinutesChoice]
    let chosen: MinutesChoice
    let choose: (MinutesChoice) -> Void
    /// Behind the last choice.
    @ViewBuilder var more: More
    @Environment(\.dynamicTypeSize) private var size
    @ScaledMetric(relativeTo: .caption) private var width: CGFloat = 78

    var body: some View {
        let columns = size.isAccessibilitySize ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: width), spacing: 8, alignment: .top)]
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(choices, id: \.self) { choice in
                let isChosen = choice == chosen
                Button { withMotion { choose(choice) } } label: { ChoiceTile(symbol: choice.symbol, name: choice.name, isChosen: isChosen) }
                    .buttonStyle(.plain).accessibilityAddTraits(isChosen ? .isSelected : [])
            }
            more
        }
    }
}

extension ChoiceTiles where More == EmptyView {
    init(choices: [MinutesChoice], chosen: MinutesChoice, choose: @escaping (MinutesChoice) -> Void) { self.init(choices: choices, chosen: chosen, choose: choose) {} }
}

private struct ChoiceTile: View {
    let symbol: String, name: String, isChosen: Bool
    @Environment(\.dynamicTypeSize) private var size

    var body: some View {
        let isRow = size.isAccessibilitySize
        let layout = isRow ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 6))
        layout {
            Image(systemName: symbol).font(.title2).frame(minHeight: 30).accessibilityHidden(true)
            Text(name).font(.caption.weight(isChosen ? .semibold : .regular)).multilineTextAlignment(isRow ? .leading : .center)
                // Tiles of one row are as high as each other.
                .lineLimit(isRow ? 3 : 2, reservesSpace: !isRow)
        }
        .frame(maxWidth: .infinity, alignment: isRow ? .leading : .center).padding(.horizontal, isRow ? 14 : 4).padding(.vertical, 10)
        .foregroundStyle(isChosen ? Ink.mine : .primary)
        .background(isChosen ? Ink.chosen : .primary.opacity(0.05), in: .rect(cornerRadius: 14))
        .overlay { if isChosen { RoundedRectangle(cornerRadius: 14).strokeBorder(Ink.mine, lineWidth: 1.5) } }
        .contentShape(.rect(cornerRadius: 14))
    }
}
