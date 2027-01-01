import QuorumCore
import SwiftUI

/// Every engine and writer with its own switch. Touching one means the user chooses for themselves from now on.
struct AdvancedModels: View {
    @Bindable var model: AppModel

    var body: some View {
        Section {
            ForEach(model.models.offered) { m in
                let trouble = model.models.trouble(m), speed = model.models.speedText(m, on: model.mac)
                HStack(spacing: Space.m) {
                    AIRow(model: model, id: m.id, name: m.name, detail: [m.score, trouble ?? speed ?? m.note.components(separatedBy: ". ")[0]].compactMap(\.self).joined(separator: " · "),
                          more: [m.note, m.score, speed].compactMap(\.self).joined(separator: "\n"))
                    Spacer(minLength: Space.s)
                    if model.models.isReady(m.id) {
                        Button(tr("Delete"), systemImage: "trash") { model.models.delete(m) }.labelStyle(.iconOnly).buttonStyle(.borderless).target()
                            .help(tr("Delete the model from this Mac"))
                        if m.role == .transcribe { Toggle(m.name, isOn: own(engines(m.id))).labelsHidden() }
                    } else if m.role == .transcribe || ModelJob.all.contains(where: { model.models.wanted($0) == m }) {
                        ModelButton(store: model.models, model: m)
                    }
                }
            }
        } header: { Text(tr("Speech to text on this Mac")) } footer: { Text(tr("Switched on: used for every meeting. With two or more you can compare them.")) }
        Section {
            EditableRows($model.settings.cloud) { $c in
                DisclosureGroup {
                    if !c.isPreset {
                        TextField(tr("Name"), text: $c.name)
                        Picker(tr("Type of API"), selection: $c.kind) {
                            Text(tr("OpenAI compatible (Audio Transcriptions)")).tag(CloudEngine.Kind.openAI)
                            Text(verbatim: "Gemini").tag(CloudEngine.Kind.gemini)
                        }
                    }
                    AddressField(title: tr("Address"), text: $c.baseURL, prompt: "https://example.com/v1")
                    EndpointNote(address: c.baseURL, endpoint: c.endpoint)
                    KeyField(account: c.id, label: c.needsKey ? tr("API key") : tr("API key, if the server asks for one"), model: model)
                    TextField(tr("Model"), text: $c.model, prompt: Text(verbatim: "whisper-large-v3"))
                    Toggle(tr("Use automatically"), isOn: engines(c.id))
                    SpeechTest(model: model, engine: c).id(c)
                    if !c.isPreset { Button(tr("Remove this service"), role: .destructive) { remove(service: c.id) } }
                } label: { AIRow(model: model, id: c.id, name: c.name, detail: c.note) }
            }
            Button(tr("Add another service")) { model.settings.cloud.append(.init(name: tr("New service"), kind: .openAI, baseURL: "", model: "")) }
        } header: { Text(tr("Speech to text online")) } footer: { Text(tr("The audio of your meeting goes to the service you choose. Check your company's rules first.")) }
        Section {
            EditableRows($model.settings.providers) { $p in
                DisclosureGroup {
                    if p.id == LLMProvider.local.id { LocalAISetup(model: model) } else {
                        TextField(tr("Name"), text: $p.name)
                    }
                    // Above the key, which is saved for the address that stands here.
                    if p.id == LLMProvider.local.id { AddressField(title: tr("Address"), text: $p.baseURL) } else { ServiceAddress(provider: $p) }
                    AddressField(title: tr("Through SSH host"), text: $p.sshHost, prompt: tr("Not used"))
                    if p.id != LLMProvider.local.id {
                        if p.kind != .ollama { KeyField(account: p.id, label: p.keyLabel, model: model) }
                        ModelField(model: model, provider: $p)
                    }
                    Toggle(tr("Use automatically"), isOn: membership($model.settings.writers, p.id))
                    TextField(tr("Tokens per request"), value: $p.budget, format: .number)
                    Text(tr("A transcript longer than the tokens per request is written in parts and merged.")).font(.small).foregroundStyle(.secondary)
                    WriterTest(model: model, provider: p).id(p)
                    Button(tr("Remove this AI"), role: .destructive) { remove(p.id) }
                } label: {
                    AIRow(model: model, id: p.id, name: p.name,
                          detail: [p.model, p.isLocal ? tr("On this Mac") : tr("The transcript leaves this Mac")].filter { !$0.isEmpty }.joined(separator: " · "))
                }
            }
            Menu(tr("Add AI")) {
                ForEach(LLMProvider.templates.filter { t in !model.settings.providers.contains { $0.id == t.id } }) { t in
                    Button(t.name) { model.settings.providers.append(t) }
                }
                Divider()
                Button(tr("Another service, by its address…")) { model.settings.providers.append(.another) }
            }.fixedSize()
        } header: { Text(tr("AIs that write minutes")) }
    }

    private func engines(_ id: String) -> Binding<Bool> { membership($model.settings.engines, id) }

    private func own(_ switched: Binding<Bool>) -> Binding<Bool> {
        Binding(get: { switched.wrappedValue }, set: {
            model.settings.quality = .own
            switched.wrappedValue = $0
        })
    }

    private func remove(_ id: String) {
        forgetKey(id)
        model.settings.writers.removeAll { $0 == id }
        model.settings.providers.removeAll { $0.id == id }
    }

    private func remove(service id: String) {
        forgetKey(id)
        model.settings.engines.removeAll { $0 == id }
        model.settings.cloud.removeAll { $0.id == id }
    }

    private func forgetKey(_ id: String) {
        try? Keychain.set("", for: id)
        model.settings.keyChanged(id, saved: false)
    }
}

/// Sends a second of silence, which proves the address, the key and the model.
private struct SpeechTest: View {
    let model: AppModel
    let engine: CloudEngine
    @State private var work: Task<Void, Never>?
    @State private var result: (isGood: Bool, text: String)?

    var body: some View {
        LabeledContent {
            HStack {
                if work != nil { ProgressView().controlSize(.small) }
                Button(tr("Test"), action: test).disabled(work != nil || !model.isReady(engine: engine.id))
            }
        } label: {
            if let result { Verdict(isGood: result.isGood, text: result.text).textSelection(.enabled) } else {
                Text(tr("Test with a second of silence")).foregroundStyle(.secondary)
            }
        }
        .onDisappear { work?.cancel() }
    }

    private func test() {
        result = nil
        work = Task {
            do {
                let key = try Keychain.key(engine.id, at: engine.keyPlace, model.settings)
                let flac = try await offMain { try Flac.encode([Int16](repeating: 0, count: sampleRate)[...]) }
                try await CloudTranscriber(uploads: model.uploads).test(engine, key: key, flac: flac)
                result = (true, tr("Works."))
            } catch { if !Task.isCancelled { result = (false, error.localizedDescription) } }
            work = nil
        }
    }
}

/// An AI in a list, with what sets it apart below its name in one line, and the rest under the pointer.
private struct AIRow: View {
    let model: AppModel
    let id: String, name: String, detail: String
    var more: String?

    var body: some View {
        let wins = model.wins(id)
        HStack(spacing: Space.s) {
            AITile(id: id, size: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                Text((wins > 0 ? tr("Chosen by you \(wins) times. ") : "") + detail).font(.small).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .help(more ?? detail)
    }
}

/// Download, progress or a tick for one model on this Mac.
struct ModelButton: View {
    let store: ModelStore
    let model: LocalModel

    var body: some View {
        switch store.status[model.id] ?? .missing {
        case .missing: Button(tr("Download \(size(model.bytes))")) { store.download(model) }
        case .downloading(let done):
            HStack(spacing: 8) {
                ProgressView(value: done).progressViewStyle(.circular).controlSize(.small)
                Text(done.formatted(.percent.precision(.fractionLength(0)))).font(.detail).monospacedDigit().foregroundStyle(.secondary)
                Button(tr("Cancel")) { store.cancel(model) }
            }
        case .failed(let why):
            HStack(spacing: 8) {
                Text(why).font(.small).foregroundStyle(Ink.warning).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                Button(tr("Try again")) { store.download(model) }
            }
        case .ready: Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Ink.done).accessibilityLabel(tr("Downloaded"))
        }
    }
}

/// Which of the models Ollama has writes the minutes, and getting others.
private struct LocalAISetup: View {
    @Bindable var model: AppModel
    @State private var other = ""

    var body: some View {
        let ai = model.localAI, chosen = model.settings.localWriter
        Group {
            if !ai.models.isEmpty {
                Picker(tr("Model"), selection: Binding(get: { chosen }, set: use)) {
                    if !ai.models.contains(chosen) { Text(chosen.isEmpty ? tr("Choose…") : chosen).tag(chosen) }
                    ForEach(ai.models, id: \.self) { Text(verbatim: $0).tag($0) }
                }
            }
            switch ai.status {
            case .unknown: ProgressView().controlSize(.small)
            case .pulling(let name, let part):
                LabeledContent {
                    HStack(spacing: 8) {
                        ProgressView(value: part).frame(width: 110)
                        Text(part.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit().foregroundStyle(.secondary)
                        Button(tr("Cancel"), action: ai.cancel)
                    }
                } label: { Text(verbatim: name) }
            case .missing, .ready, .failed:
                LabeledContent {
                    HStack {
                        TextField(tr("Another model"), text: $other, prompt: Text(verbatim: "llama4:8b")).labelsHidden().onSubmit(pull)
                        Button(tr("Download"), action: pull).disabled(other.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } label: {
                    Text(tr("Another model"))
                    if case .failed(let why) = ai.status { Text(why).foregroundStyle(Ink.warning) } else { Text(tr("Any name from ollama.com/library")) }
                }
            }
        }
        .onAppear { ai.refresh() }
    }

    private func pull() {
        let name = other.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        model.localAI.pull(name) {
            use(name)
            other = ""
        }
    }

    private func use(_ name: String) {
        model.settings.quality = .own
        model.settings.localWriter = name
    }
}
