import QuorumCore
import SwiftUI

/// How the minutes are written.
struct MinutesPage: View {
    @Environment(PhoneModel.self) private var model
    /// The prompt whose page is open.
    @State private var editing: String?

    var body: some View {
        @Bindable var model = model
        Form {
            Picker(tr("Language of the minutes"), selection: $model.settings.minutesLanguage) {
                Text(tr("As the app")).tag("")
                ForEach(["vi", "en"], id: \.self) { Text(L10n.name(of: $0)).tag($0) }
            }
            Section(tr("Kind of minutes")) {
                ChoiceTiles(choices: [.open] + MinutesKind.guessed.map(MinutesChoice.kind), chosen: model.settings.defaultChoice) {
                    model.settings.defaultChoice = $0
                }
            }
            Section(tr("Saved prompts")) {
                ForEach(model.settings.prompts, content: row)
                Menu {
                    Button(tr("Empty")) { add(MinutesPrompt(name: "", text: "")) }
                    Divider()
                    ForEach(PromptStarter.allCases, id: \.self) { starter in
                        Button(starter.name) { add(MinutesPrompt(name: starter.name, text: starter.text)) }
                    }
                } label: {
                    Label(tr("New prompt"), systemImage: "plus").frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                }
            }
            Section(tr("For every meeting")) {
                TextField(tr("e.g. Always name the Jira ticket of a task"), text: $model.settings.minutesInstructions, axis: .vertical).lineLimit(3...10)
            }
        }
        .navigationTitle(tr("Minutes"))
        .navigationDestination(item: $editing) { PromptPage(id: $0) }
    }

    private func add(_ prompt: MinutesPrompt) {
        model.settings.save(prompt)
        editing = prompt.id
    }

    /// The circle makes it the default, or takes that back; the rest opens it.
    private func row(_ prompt: MinutesPrompt) -> some View {
        let isDefault = model.settings.defaultChoice == .prompt(prompt)
        return HStack(spacing: 12) {
            Button {
                withMotion { model.settings.defaultChoice = isDefault ? .open : .prompt(prompt) }
            } label: {
                Image(systemName: isDefault ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(isDefault ? Ink.mine : Ink.quiet)
                    .frame(minWidth: 32, minHeight: 44).contentShape(.rect)
            }
            .accessibilityLabel(tr("Make default")).accessibilityAddTraits(isDefault ? .isSelected : [])
            Button { editing = prompt.id } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(prompt.title).foregroundStyle(.primary)
                        Text(prompt.text.replacingOccurrences(of: "\n", with: " ")).font(.footnote).foregroundStyle(Ink.quiet).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                }
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .swipeActions {
            Button(tr("Delete"), systemImage: "trash", role: .destructive) { model.settings.deletePrompt(prompt.id) }
        }
    }
}

/// One saved prompt, changed in place.
private struct PromptPage: View {
    let id: String
    @Environment(PhoneModel.self) private var model

    var body: some View {
        Form {
            Section(tr("Name")) { TextField(tr("Name"), text: field(\.name)) }
            Section(tr("Prompt")) {
                TextEditor(text: field(\.text)).frame(minHeight: 260).accessibilityLabel(tr("Prompt"))
            }
        }
        .navigationTitle(prompt?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        // One that was added and left blank is no prompt.
        .onDisappear { if let prompt, prompt.name.isEmpty, prompt.text.isEmpty { model.settings.deletePrompt(id) } }
    }

    private var prompt: MinutesPrompt? { model.settings.prompts.first { $0.id == id } }

    private func field(_ path: WritableKeyPath<MinutesPrompt, String>) -> Binding<String> {
        Binding(get: { prompt?[keyPath: path] ?? "" }, set: { new in
            guard var changed = prompt else { return }
            changed[keyPath: path] = new
            model.settings.save(changed)
        })
    }
}
