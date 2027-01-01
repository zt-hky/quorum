import QuorumCore
import SwiftUI

struct SettingsView: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var word = ""
    /// The AI whose page was opened to add it. It enters the settings when something was filled in.
    @State private var added: LLMProvider?
    /// Used when the sheet closes: another language draws the whole app anew, which would close it at once.
    @State private var language: String?

    #if DEBUG
        init(adding: LLMProvider? = nil) { _added = State(initialValue: adding) }
    #endif

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    ForEach(model.settings.providers) { provider in
                        NavigationLink { AIEditor(provider: provider) } label: {
                            HStack(spacing: 12) {
                                AITile(id: provider.id)
                                VStack(alignment: .leading, spacing: 2) {
                                    let missing = model.missing(provider)
                                    Text(provider.name.isEmpty ? provider.baseURL : provider.name)
                                    Text(missing ?? provider.model).font(.subheadline).foregroundStyle(missing == nil ? Ink.quiet : Ink.warning)
                                }
                                Spacer()
                                if model.settings.writers.contains(provider.id) { Image(systemName: "checkmark").foregroundStyle(Ink.mine).accessibilityLabel(tr("In use")) }
                            }
                        }
                    }
                    Menu(tr("Add AI"), systemImage: "plus") {
                        ForEach(LLMProvider.templates.filter { t in !t.isLocal && !model.settings.providers.contains { $0.id == t.id } }) { t in
                            Button(t.name) { added = t }
                        }
                        Divider()
                        Button(tr("Another service, by its address…")) { added = .init(name: "", kind: .openAI, baseURL: "", model: "") }
                    }
                    if model.writer != nil {
                        Toggle(tr("Write minutes when a recording ends"), isOn: Binding(get: { model.settings.autoProcess != .never }, set: { model.settings.autoProcess = $0 ? .afterStop : .never }))
                    }
                } header: { Text(tr("AIs that write minutes")) } footer: { Text(tr("The words of the meeting go to the AI you choose, the sound never does.")) }

                Section(tr("While recording")) {
                    Toggle(tr("Show the words as they are said"), isOn: $model.settings.liveTranscript)
                    NavigationLink { Languages() } label: {
                        LabeledContent(tr("Languages spoken"), value: model.settings.languages.map { L10n.name(of: $0) }.joined(separator: ", "))
                    }
                }

                Section {
                    ForEach(model.settings.keywords) { Text($0.text) }.onDelete { model.settings.keywords.remove(atOffsets: $0) }
                    TextField(tr("Add a name or term"), text: $word).textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done).onSubmit(addWord)
                } header: { Text(tr("Keywords")) } footer: { Text(tr("Names and terms of your work, written the way they should appear.")) }

                Section(tr("Minutes")) {
                    Picker(tr("Language of the minutes"), selection: $model.settings.minutesLanguage) {
                        Text(tr("As the app")).tag("")
                        ForEach(["vi", "en"], id: \.self) { Text(L10n.name(of: $0)).tag($0) }
                    }
                    TextField(tr("Instructions for the writer"), text: $model.settings.minutesInstructions, axis: .vertical).lineLimit(1...5)
                }

                Section {
                    // All that take up room, also when another one is missing.
                    ForEach(LocalModel.all.filter { model.models.isReady($0.id) }) { one in
                        LabeledContent { Text(one.bytes.formatted(.byteCount(style: .file).locale(L10n.locale))) } label: {
                            HStack(spacing: 12) {
                                AITile(id: one.id)
                                Text(one.name)
                            }
                        }
                            .swipeActions(allowsFullSwipe: false) { Button(tr("Delete"), role: .destructive) { model.models.delete(one) } }
                    }
                    if !model.hasModels { ModelCard().listRowInsets(EdgeInsets()) }
                } header: { Text(tr("Models on this iPhone")) }

                Section {
                    Picker(tr("Language of the app"), selection: Binding(get: { language ?? model.settings.appLanguage }, set: { language = $0 })) {
                        Text(tr("As the iPhone")).tag("")
                        ForEach(L10n.languages, id: \.code) { Text($0.name).tag($0.code) }
                    }
                    if let language, language != model.settings.appLanguage { Text(tr("The language changes when you close Settings.")).font(.subheadline).foregroundStyle(Ink.quiet) }
                } footer: { Text(tr("An iPhone lets no app hear calls of other apps. Quorum records what the microphone hears in the room; calls are recorded on the Mac.")) }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(tr("Settings")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("Done")) { dismiss() } } }
            .navigationDestination(item: $added) { AIEditor(provider: $0) }
        }
        .onDisappear {
            addWord()
            if let language { model.settings.appLanguage = language }
        }
    }

    private func addWord() {
        let new = word.trimmingCharacters(in: .whitespacesAndNewlines)
        if !new.isEmpty, !model.settings.keywords.contains(where: { $0.text == new }) { model.settings.keywords.append(Keyword(new)) }
        word = ""
    }
}

private extension PhoneModel {
    /// A key is saved, but for another host than the one in the address now, so it is not sent there.
    func isKeyLost(_ provider: LLMProvider) -> Bool {
        provider.kind != .ollama && keys.has(provider.id) && (try? settings.keyAccount(provider.id, at: provider.keyPlace, saved: { keys.has($0) })) == nil
    }

    /// What an AI still needs before it can be asked. `typed`: a key stands in the field and is saved before the question.
    func missing(_ provider: LLMProvider, typed: Bool = false) -> String? {
        if provider.endpoint == nil { return tr("No valid address yet") }
        if !typed, isKeyLost(provider) || provider.needsKey && !keys.has(provider.id) { return tr("No API key yet") }
        return provider.model.isEmpty ? tr("No model chosen") : nil
    }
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
                    if isOn { Image(systemName: "checkmark").foregroundStyle(Ink.mine).accessibilityHidden(true) }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityAddTraits(isOn ? .isSelected : [])
        }
        .navigationTitle(tr("Languages spoken")).navigationBarTitleDisplayMode(.inline)
    }
}

/// An AI online: where it is, the key, and which of its models writes.
private struct AIEditor: View {
    private enum Field { case address, key }

    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State var provider: LLMProvider
    @State private var key = ""
    /// Why the key could not be saved.
    @State private var refusal: String?
    @State private var models: [String] = []
    /// Which service `models` or `problem` came from.
    @State private var listed: [String]?
    @State private var problem: String?
    @State private var listing: Task<Void, Never>?
    /// Says nothing any more about an AI that was changed since.
    @State private var test: (of: LLMProvider, isGood: Bool, text: String)?
    @State private var work: Task<Void, Never>?
    @State private var asksRemoval = false
    @State private var isRemoved = false
    @FocusState private var focus: Field?

    var body: some View {
        let missing = model.missing(provider, typed: !key.isEmpty)
        Form {
            service
            if provider.kind != .ollama { keys }
            choice
            trial(missing)
            Section {
                let isOn = model.settings.writers == [provider.id]
                Toggle(tr("Writes my minutes"), isOn: Binding(get: { isOn }, set: { on in
                    load()
                    // Switched on by hand, next to the words that say what it sends.
                    model.settings.writers = on ? [provider.id] : []
                    if on { model.settings.autoProcess = .afterStop }
                }))
                .disabled(missing != nil && !isOn)
            } footer: { Text(tr("The words of each meeting are sent to this service when the recording ends. In Settings you can have it wait for you.")) }
            Section {
                Button(tr("Remove this AI"), role: .destructive) { asksRemoval = true }
                    .confirmationDialog(tr("Remove this AI?"), isPresented: $asksRemoval, titleVisibility: .visible) {
                        Button(tr("Remove this AI"), role: .destructive, action: remove)
                    } message: { Text(tr("Its API key is deleted from this iPhone too.")) }
            }
        }
        .scrollDismissesKeyboard(.interactively).submitLabel(.done)
        .navigationTitle(provider.name.isEmpty ? tr("New AI") : provider.name).navigationBarTitleDisplayMode(.inline)
        .onAppear { load() }
        // An address or a key counts when its field is left: a half typed one is not asked for its models.
        .onChange(of: focus) { old, _ in if old != nil { load() } }
        .onChange(of: provider.kind) { load() }
        // Who gets the key from the browser may find the app started anew.
        .onChange(of: phase) { if phase == .background { save() } }
        .onDisappear {
            work?.cancel()
            listing?.cancel()
            save()
        }
    }

    private var service: some View {
        Section {
            TextField(tr("Name"), text: $provider.name).autocorrectionDisabled()
            Picker(tr("Type of API"), selection: $provider.kind) { ForEach(LLMProvider.Kind.allCases, id: \.self) { Text($0.name).tag($0) } }
            TextField(tr("Address"), text: $provider.baseURL, prompt: Text(verbatim: provider.kind.example)).focused($focus, equals: .address)
                .keyboardType(.URL).textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
        } header: { Text(tr("Service")) } footer: {
            if provider.baseURL.isEmpty { Text(tr("The type and the address are in the documentation of the service. Most speak the first type.")) } else if let endpoint = provider.endpoint {
                if provider.isLocalAddress { Text(tr("This address means the iPhone itself. Enter the one your computer has in your network.")).foregroundStyle(Ink.warning) } else {
                    Text(tr("Requests go to \(endpoint.absoluteString.removingPercentEncoding ?? endpoint.absoluteString)"))
                }
            } else if focus != .address {
                Text(tr("Enter a whole address that begins with https://. Plain http:// is only for your own network.")).foregroundStyle(Ink.warning)
            }
        }
    }

    private var keys: some View {
        Section {
            let isSaved = model.keys.has(provider.id), isLost = model.isKeyLost(provider)
            SecureField(isSaved && !isLost ? tr("Saved. Enter another one to replace it.") : provider.needsKey ? tr("API key") : tr("API key, if the server asks for one"), text: $key)
                .focused($focus, equals: .key)
                // Typing adds one character at a time. More at once is a paste, after which nobody looks for a Return key.
                .onChange(of: key) { old, new in if new.count > old.count + 7 { load() } }
            if isSaved { Button(tr("Delete the API key"), role: .destructive, action: forgetKey) }
        } header: { Text(tr("API key")) } footer: {
            if let refusal { Text(refusal).foregroundStyle(Ink.warning) } else if model.isKeyLost(provider), key.isEmpty, focus != .address, provider.endpoint != nil {
                Text(tr("The API key was not saved for \(provider.keyPlace). Enter it again.")).foregroundStyle(Ink.warning)
            } else { Text(tr("Kept in the Keychain of this iPhone and sent only to this service.")) }
        }
    }

    private var choice: some View {
        Section {
            TextField(tr("Model"), text: $provider.model).textInputAutocapitalization(.never).autocorrectionDisabled()
            if listing != nil {
                Asking {
                    listing?.cancel()
                    listing = nil
                }
            } else if models.isEmpty {
                Button(tr("Show the models of this service")) { load(again: true) }.disabled(provider.endpoint == nil)
            } else {
                Picker(tr("Models of this service"), selection: $provider.model) {
                    if !models.contains(provider.model) { Text(provider.model.isEmpty ? tr("Choose…") : provider.model).tag(provider.model) }
                    ForEach(models, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.navigationLink)
            }
            if let problem { Text(problem).font(.subheadline).foregroundStyle(Ink.warning) }
        } header: { Text(tr("Model")) } footer: { if problem != nil { networkHint } }
    }

    private func trial(_ missing: String?) -> some View {
        let test = test.flatMap { $0.of == provider ? $0 : nil }
        return Section {
            if let work { Asking { work.cancel() } } else {
                Button(tr("Test with one short question"), action: ask).disabled(missing != nil)
            }
            if let test { Label(test.text, systemImage: test.isGood ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(test.isGood ? Ink.done : Ink.warning).font(.subheadline) }
        } footer: {
            if let missing { Text(missing) } else if test?.isGood == false, problem == nil { networkHint }
        }
    }

    /// iOS says only that there is no connection, also when it was the one to refuse it.
    @ViewBuilder private var networkHint: some View {
        if !provider.needsKey, !provider.isLocalAddress {
            Text(tr("If this AI runs in your own network, the iPhone must be in the same Wi-Fi or VPN, and Quorum must be allowed in Settings → Privacy & Security → Local Network."))
        }
    }

    /// Into the settings; the key goes to the Keychain, bound to the address that stands here. An AI of which nothing was filled in is not
    /// kept.
    private func save() {
        func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        provider.name = trimmed(provider.name)
        provider.baseURL = trimmed(provider.baseURL)
        provider.model = trimmed(provider.model)
        if provider.name.isEmpty, provider.endpoint != nil { provider.name = provider.keyPlace }
        let new = trimmed(key)
        guard !isRemoved, !provider.name.isEmpty || !provider.baseURL.isEmpty else { return }
        if let i = model.settings.providers.firstIndex(where: { $0.id == provider.id }) { model.settings.providers[i] = provider } else {
            guard !new.isEmpty || !LLMProvider.templates.contains(provider) else { return }
            model.settings.providers.append(provider)
        }
        guard !new.isEmpty, provider.endpoint != nil else { return }
        do {
            try Keychain.set(new, for: provider.id)
            model.settings.keyChanged(provider.id, saved: true)
            (key, refusal) = ("", nil)
            keyChanged()
        } catch { refusal = error.localizedDescription }
    }

    /// What was asked with the old key says nothing about the new one.
    private func keyChanged() {
        work?.cancel()
        (test, listed) = (nil, nil)
    }

    private func forgetKey() {
        try? Keychain.set("", for: provider.id)
        model.settings.keyChanged(provider.id, saved: false)
        keyChanged()
        load()
    }

    private func remove() {
        isRemoved = true
        try? Keychain.set("", for: provider.id)
        model.settings.keyChanged(provider.id, saved: false)
        model.settings.writers.removeAll { $0 == provider.id }
        model.settings.providers.removeAll { $0.id == provider.id }
        dismiss()
    }

    private func secret() throws -> String { provider.kind == .ollama ? "" : try Keychain.key(provider.id, at: provider.keyPlace, model.settings) }

    /// The models of the service, once for each address and key; `again` when the user asks.
    private func load(again: Bool = false) {
        save()
        let asked = provider, place = [asked.kind.rawValue, asked.baseURL]
        guard !isRemoved, again || listed != place else { return }
        listing?.cancel()
        (models, problem, listed, listing) = ([], nil, place, nil)
        guard asked.endpoint != nil else { return }
        let key: String
        do { key = try secret() } catch {
            // The words below the key say the same.
            if again { problem = error.localizedDescription }
            return
        }
        guard again || !key.isEmpty || !asked.needsKey else { return }
        listing = Task {
            do {
                let found = try await LLMClient().models(asked, key: key)
                guard !Task.isCancelled else { return }
                // A gateway may name a model once for each service behind it. They come sorted.
                models = found.reduce(into: [String]()) { if $0.last != $1 { $0.append($1) } }
                if models.isEmpty { problem = tr("This service does not list its models. Type the name of one.") }
                if provider.model.isEmpty, let first = Prices.suggested(asked.id, from: models) { provider.model = first }
            } catch {
                guard !Task.isCancelled else { return }
                problem = error.localizedDescription
            }
            listing = nil
        }
    }

    private func ask() {
        load()
        test = nil
        let asked = provider
        work = Task {
            do {
                let key = try secret()
                let took = try await ContinuousClock().measure { try await LLMClient().test(asked, key: key) }
                test = (asked, true, tr("Works. It answered in \(max(1, Int(took.components.seconds))) s."))
            } catch { if !Task.isCancelled { test = (asked, false, error.localizedDescription) } }
            work = nil
            if let test { AccessibilityNotification.Announcement(test.text).post() }
        }
    }
}

private struct Asking: View {
    let cancel: () -> Void

    var body: some View {
        HStack {
            ProgressView()
            Text(tr("Asking…")).foregroundStyle(Ink.quiet)
            Spacer()
            // Borderless, or a tap anywhere in the row would cancel.
            Button(tr("Cancel"), action: cancel).buttonStyle(.borderless)
        }
    }
}
