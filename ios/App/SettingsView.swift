import QuorumCore
import SwiftUI

struct SettingsView: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var word = ""

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    ForEach(model.settings.providers) { provider in
                        NavigationLink { AIEditor(provider: provider) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(provider.name)
                                    Text(provider.model.isEmpty ? tr("No model chosen") : provider.model).font(.subheadline).foregroundStyle(Ink.quiet)
                                }
                                Spacer()
                                if model.settings.writers.contains(provider.id) { Image(systemName: "checkmark").foregroundStyle(Ink.mine).accessibilityLabel(tr("In use")) }
                            }
                        }
                    }
                    Menu(tr("Add AI"), systemImage: "plus") {
                        ForEach(LLMProvider.templates.filter { t in !t.isLocal && !model.settings.providers.contains { $0.id == t.id } }) { t in
                            Button(t.name) { add(t) }
                        }
                        Divider()
                        Button(tr("Another service, by its address…")) { add(.init(name: tr("New AI"), kind: .openAI, baseURL: "", model: "")) }
                    }
                    if model.writer != nil {
                        Toggle(tr("Write minutes when a recording ends"), isOn: Binding(get: { model.settings.autoProcess != .never }, set: { model.settings.autoProcess = $0 ? .afterStop : .never }))
                    }
                } header: { Text(tr("AIs that write minutes")) } footer: { Text(tr("The words of the meeting go to the AI you choose, the sound never does.")) }

                Section(tr("Recording")) {
                    Toggle(tr("Show the words as they are said"), isOn: $model.settings.liveTranscript)
                    NavigationLink { Languages() } label: {
                        LabeledContent(tr("Languages spoken"), value: model.settings.languages.map { L10n.name(of: $0) }.joined(separator: ", "))
                    }
                }

                Section {
                    ForEach(model.settings.keywords) { Text($0.text) }.onDelete { model.settings.keywords.remove(atOffsets: $0) }
                    TextField(tr("Add a name or term"), text: $word).autocorrectionDisabled().onSubmit {
                        let new = word.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !new.isEmpty, !model.settings.keywords.contains(where: { $0.text == new }) { model.settings.keywords.append(Keyword(new)) }
                        word = ""
                    }
                } header: { Text(tr("Keywords")) } footer: { Text(tr("Names and terms of your work, written the way they should appear.")) }

                Section(tr("Minutes")) {
                    Picker(tr("Language of the minutes"), selection: $model.settings.minutesLanguage) {
                        Text(tr("As the app")).tag("")
                        ForEach(["vi", "en"], id: \.self) { Text(L10n.name(of: $0)).tag($0) }
                    }
                    TextField(tr("Instructions for the writer"), text: $model.settings.minutesInstructions, axis: .vertical).lineLimit(1...5)
                }

                Section {
                    if model.hasModels {
                        ForEach(model.wanted) { one in
                            LabeledContent(one.name) { Text(one.bytes.formatted(.byteCount(style: .file).locale(L10n.locale))) }
                                .swipeActions { Button(tr("Delete"), role: .destructive) { model.models.delete(one) } }
                        }
                    } else { ModelCard().listRowInsets(EdgeInsets()) }
                } header: { Text(tr("Models on this iPhone")) }

                Section {
                    Picker(tr("Language of the app"), selection: $model.settings.appLanguage) {
                        Text(tr("As the iPhone")).tag("")
                        ForEach(L10n.languages, id: \.code) { Text($0.name).tag($0.code) }
                    }
                } footer: { Text(tr("An iPhone lets no app hear calls of other apps. Quorum records what the microphone hears in the room; calls are recorded on the Mac.")) }
            }
            .navigationTitle(tr("Settings")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("Done")) { dismiss() } } }
        }
    }

    private func add(_ provider: LLMProvider) { model.settings.providers.append(provider) }
}

private struct Languages: View {
    @Environment(PhoneModel.self) private var model

    var body: some View {
        List(AppSettings.spokenLanguages, id: \.self) { code in
            let isOn = model.settings.languages.contains(code)
            Button {
                if !isOn { model.settings.languages.append(code) } else if model.settings.languages.count > 1 { model.settings.languages.removeAll { $0 == code } }
            } label: {
                HStack {
                    Text(L10n.name(of: code)).foregroundStyle(.primary)
                    Spacer()
                    if isOn { Image(systemName: "checkmark").foregroundStyle(Ink.mine) }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
        }
        .navigationTitle(tr("Languages spoken"))
    }
}

/// An AI online: where it is, the key, and which of its models writes.
private struct AIEditor: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var provider: LLMProvider
    @State private var key = ""
    @State private var models: [String] = []
    @State private var problem: String?
    @State private var test: (isGood: Bool, text: String)?
    @State private var work: Task<Void, Never>?

    var body: some View {
        Form {
            Section {
                TextField(tr("Name"), text: $provider.name)
                Picker(tr("Type of API"), selection: $provider.kind) { ForEach(LLMProvider.Kind.allCases, id: \.self) { Text($0.name).tag($0) } }
                TextField(provider.kind.example, text: $provider.baseURL).keyboardType(.URL).textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            } header: { Text(tr("Service")) } footer: {
                if let endpoint = provider.endpoint { Text(tr("Requests go to \(endpoint.absoluteString)")) } else if !provider.baseURL.isEmpty {
                    Text(tr("Enter a whole address that begins with https://. Plain http:// is only for this Mac and your own network.")).foregroundStyle(Ink.warning)
                }
            }
            if provider.kind != .ollama {
                Section {
                    SecureField(model.keys.has(provider.id) ? tr("Saved. Enter another one to replace it.") : tr("API key"), text: $key).onSubmit { Task { await load() } }
                } header: { Text(tr("API key")) } footer: { Text(tr("Kept in the Keychain of this iPhone and sent only to this service.")) }
            }
            Section {
                TextField(tr("Model"), text: $provider.model).textInputAutocapitalization(.never).autocorrectionDisabled()
                if models.isEmpty {
                    Button(tr("Show the models of this service")) { Task { await load() } }.disabled(provider.endpoint == nil)
                } else {
                    Picker(tr("Models of this service"), selection: $provider.model) {
                        if !models.contains(provider.model) { Text(provider.model.isEmpty ? tr("Choose…") : provider.model).tag(provider.model) }
                        ForEach(models, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                }
                if let problem { Text(problem).font(.subheadline).foregroundStyle(Ink.warning) }
            } header: { Text(tr("Model")) }
            Section {
                if let work {
                    HStack {
                        ProgressView()
                        Text(tr("Asking…")).foregroundStyle(Ink.quiet)
                        Spacer()
                        Button(tr("Cancel")) { work.cancel() }
                    }
                } else {
                    Button(tr("Test with one short question"), action: ask).disabled(provider.endpoint == nil || provider.model.isEmpty)
                }
                if let test { Label(test.text, systemImage: test.isGood ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(test.isGood ? Ink.done : Ink.warning).font(.subheadline) }
            }
            Section {
                Toggle(tr("Writes my minutes"), isOn: Binding(get: { model.settings.writers == [provider.id] }, set: { on in
                    save()
                    // Switched on by hand, next to the words that say what it sends.
                    model.settings.writers = on ? [provider.id] : []
                    if on { model.settings.autoProcess = .afterStop }
                }))
                .disabled(provider.endpoint == nil || provider.model.isEmpty)
            } footer: { Text(tr("The words of each meeting are sent to this service when the recording ends. In Settings you can have it wait for you.")) }
            Section {
                Button(tr("Remove this AI"), role: .destructive) {
                    work?.cancel()
                    try? Keychain.set("", for: provider.id)
                    model.settings.keyChanged(provider.id, saved: false)
                    model.settings.writers.removeAll { $0 == provider.id }
                    model.settings.providers.removeAll { $0.id == provider.id }
                    dismiss()
                }
            }
        }
        .navigationTitle(provider.name).navigationBarTitleDisplayMode(.inline)
        .task { if model.keys.has(provider.id) || !provider.needsKey && provider.endpoint != nil { await load() } }
        .onDisappear {
            work?.cancel()
            save()
        }
    }

    /// Into the settings; the key goes to the Keychain, bound to the address that stands here.
    private func save() {
        provider.baseURL = provider.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        provider.model = provider.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let i = model.settings.providers.firstIndex(where: { $0.id == provider.id }) else { return }
        model.settings.providers[i] = provider
        let new = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty else { return }
        do {
            try Keychain.set(new, for: provider.id)
            model.settings.keyChanged(provider.id, saved: true)
            key = ""
        } catch { problem = error.localizedDescription }
    }

    private func secret() throws -> String { provider.kind == .ollama ? "" : try Keychain.key(provider.id, at: provider.keyPlace, model.settings) }

    private func load() async {
        save()
        do {
            models = try await LLMClient().models(provider, key: secret())
            problem = nil
            if provider.model.isEmpty, let first = Prices.suggested(provider.id, from: models) { provider.model = first }
        } catch { if !Task.isCancelled { (models, problem) = ([], error.localizedDescription) } }
    }

    private func ask() {
        save()
        test = nil
        work = Task {
            do {
                let took = try await ContinuousClock().measure { try await LLMClient().test(provider, key: secret()) }
                test = (true, tr("Works. It answered in \(max(1, Int(took.components.seconds))) s."))
            } catch { if !Task.isCancelled { test = (false, error.localizedDescription) } }
            work = nil
        }
    }
}
