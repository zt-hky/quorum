import QuorumCore
import SwiftUI

/// The ways minutes can be written, as the rows of a picker.
struct ChoiceOptions: View {
    let prompts: [MinutesPrompt]

    var body: some View {
        Text(MinutesChoice.open.name).tag(MinutesChoice.open)
        Divider()
        ForEach(MinutesKind.guessed, id: \.self) { Text($0.name).tag(MinutesChoice.kind($0)) }
        if !prompts.isEmpty {
            Divider()
            ForEach(prompts) { Text($0.title).tag(MinutesChoice.prompt($0)) }
        }
    }
}

// MARK: - Settings

/// The user's saved prompts: which is the default, and the way to write, change and delete them.
struct PromptsSection: View {
    @Bindable var model: AppModel
    @State private var editing: MinutesPrompt?
    @State private var deleting: MinutesPrompt?

    var body: some View {
        Section(tr("Saved prompts")) {
            ForEach(model.settings.prompts, content: row)
            HStack {
                if model.settings.prompts.isEmpty {
                    Text(tr("Keep what you often ask, or start from a ready-made one.")).foregroundStyle(.secondary)
                }
                Spacer()
                Menu(tr("New prompt"), systemImage: "plus") {
                    Button(tr("Empty")) { editing = MinutesPrompt(name: "", text: "") }
                    Divider()
                    ForEach(PromptStarter.allCases, id: \.self) { starter in
                        Button(starter.name) { editing = MinutesPrompt(name: starter.name, text: starter.text) }
                    }
                }
                .fixedSize()
            }
        }
        .sheet(item: $editing) { prompt in PromptEditor(prompt: prompt) { model.settings.save($0) } }
        .confirmationDialog(tr("Delete “\(deleting?.title ?? "")”?"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            presenting: deleting) { prompt in
            Button(tr("Delete"), role: .destructive) { withMotion { model.settings.deletePrompt(prompt.id) } }
        } message: { _ in
            Text(tr("Meetings written after it keep their copy."))
        }
    }

    private func row(_ prompt: MinutesPrompt) -> some View {
        let isDefault = model.settings.defaultChoice == .prompt(prompt)
        return HStack(spacing: Space.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(prompt.title).lineLimit(1)
                Text(prompt.text.replacingOccurrences(of: "\n", with: " ")).font(.small).foregroundStyle(.secondary).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: Space.s)
            if isDefault {
                Label(tr("Default"), systemImage: "checkmark").labelGap(Space.xs).font(.small).foregroundStyle(Ink.mine).fixedSize()
            } else {
                Button(tr("Make default")) { withMotion { model.settings.defaultChoice = .prompt(prompt) } }.buttonStyle(TextButton()).font(.small).fixedSize()
            }
            Button { editing = prompt } label: { Image(systemName: "pencil").target() }.accessibilityLabel(tr("Edit")).help(tr("Edit"))
            Button { deleting = prompt } label: { Image(systemName: "trash").target() }.accessibilityLabel(tr("Delete")).help(tr("Delete"))
        }
        .buttonStyle(.borderless)
    }
}

/// A saved prompt to write or change, with room to read all of it.
struct PromptEditor: View {
    @State var prompt: MinutesPrompt
    let save: (MinutesPrompt) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            TextField(tr("Name"), text: $prompt.name, prompt: Text(tr("Name"))).textFieldStyle(.roundedBorder).labelsHidden()
            PromptText(text: $prompt.text, label: tr("Prompt"), hint: tr("e.g. Only risks and open decisions, the most urgent first"))
                .frame(minHeight: 260)
            HStack {
                Spacer()
                Button(tr("Cancel"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Save")) {
                    prompt.name = prompt.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    prompt.text = prompt.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    save(prompt)
                    dismiss()
                }
                .keyboardShortcut(.return, modifiers: .command).prominentButton()
                .disabled(prompt.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(Space.xl).frame(width: 520)
    }
}

/// A box to write several lines in, which says what for while it is empty.
private struct PromptText: View {
    @Binding var text: String
    let label: String, hint: String

    var body: some View {
        TextEditor(text: $text).font(.reading).scrollContentBackground(.hidden).padding(Space.s)
            .accessibilityLabel(label).accessibilityHint(hint)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    // Where the cursor of the editor stands.
                    Text(hint).font(.reading).foregroundStyle(.tertiary).padding(.vertical, Space.s).padding(.horizontal, Space.s + 5)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: Radius.chip))
            .overlay(RoundedRectangle(cornerRadius: Radius.chip).strokeBorder(.separator))
    }
}

// MARK: - One meeting

/// What one meeting's minutes must do, and writing them again with it. What stands here is kept with the meeting.
struct MeetingPromptForm: View {
    let model: AppModel
    let meeting: Meeting
    let writer: String
    let close: () -> Void
    /// Nil until the user picks one, so that a meeting keeps following the settings.
    @State private var choice: MinutesChoice?
    @State private var request: String
    /// The name being typed for the text to save as a prompt.
    @State private var name: String?

    init(model: AppModel, meeting: Meeting, writer: String, close: @escaping () -> Void) {
        (self.model, self.meeting, self.writer, self.close) = (model, meeting, writer, close)
        _request = State(initialValue: meeting.request ?? "")
    }

    private var typed: String { request.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text(tr("Prompt for this meeting")).font(.strong).accessibilityAddTraits(.isHeader)
            Picker(tr("Kind of minutes"), selection: Binding(get: { choice ?? model.settings.choice(for: meeting) }, set: { choice = $0 })) {
                ChoiceOptions(prompts: model.settings.prompts(for: meeting))
            }
            PromptText(text: $request, label: tr("Prompt for this meeting"), hint: tr("What must these minutes do? e.g. Put the budget first"))
                .frame(height: 140)
            if name != nil {
                HStack {
                    TextField(tr("Name"), text: Binding(get: { name ?? "" }, set: { name = $0 }), prompt: Text(tr("Name"))).textFieldStyle(.roundedBorder)
                        .labelsHidden().onSubmit(saveAsPrompt)
                    Button(tr("Save"), action: saveAsPrompt).disabled(typed.isEmpty)
                }
            }
            HStack {
                Button(tr("Save as prompt…")) { withMotion { name = "" } }.disabled(typed.isEmpty || name != nil)
                Spacer()
                Button(tr("Write the minutes again")) {
                    keep()
                    model.rewrite(meeting.id, as: choice, by: writer)
                    close()
                }
                .keyboardShortcut(.return, modifiers: .command).prominentButton().disabled(model.jobs[meeting.id] != nil)
                .help("⌘↩")
            }
        }
        .padding(Space.l).frame(width: 420)
        .onDisappear(perform: keep)
    }

    /// The text becomes a saved prompt, and this meeting is written after it.
    private func saveAsPrompt() {
        guard !typed.isEmpty else { return }
        let prompt = MinutesPrompt(name: (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines), text: typed)
        model.settings.save(prompt)
        withMotion { (choice, request, name) = (.prompt(prompt), "", nil) }
    }

    private func keep() {
        model.update(meeting.id) {
            if let choice { $0.choose(choice) }
            $0.request = typed.isEmpty ? nil : typed
        }
    }
}
