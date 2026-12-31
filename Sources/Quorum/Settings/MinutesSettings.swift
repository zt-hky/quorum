import QuorumCore
import SwiftUI

/// How good, written by whom, when and how. The lists of every model stand below, for those who open them.
struct MinutesSettings: View {
    @Bindable var model: AppModel
    @AppStorage("showsEveryModel", store: .quorum) private var advanced = false

    var body: some View {
        Form {
            Section {
                QualityPicker(model: model)
                ModelDownload(model: model)
            }
            WriterSection(model: model)
            AutomaticSection(model: model)
            StyleSection(model: model)
            Section {
                Button { withAnimation { advanced.toggle() } } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tr("Advanced"))
                            Text(tr("Every model, several AIs at once, services for speech, addresses")).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").rotationEffect(.degrees(advanced ? 90 : 0)).foregroundStyle(.secondary).accessibilityHidden(true)
                    }.contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityValue(advanced ? tr("Shown") : tr("Hidden"))
            }
            if advanced { AdvancedModels(model: model) }
        }
        .formStyle(.grouped)
        .onAppear { model.localAI.refresh() }
    }
}

/// The models of the chosen quality: here, on the way, or a button to fetch them.
private struct ModelDownload: View {
    let model: AppModel

    var body: some View {
        let setup = model.setup
        if setup.isComplete {
            Verdict(isGood: true, text: tr("Everything is on this Mac.")).font(.callout)
        } else {
            ModelParts(setup: setup)
            HStack {
                Spacer()
                if setup.isRunning { Button(tr("Cancel"), action: setup.cancel) } else {
                    Button(tr("Download \(size(setup.bytesLeft))"), action: setup.start).buttonStyle(.borderedProminent).disabled(setup.tooLittleSpace != nil)
                }
            }
        }
    }
}

private struct WriterSection: View {
    @Bindable var model: AppModel

    var body: some View {
        let writer = model.settings.writer, isLocal = writer?.isLocal != false
        // A server of the user's own is entered like an online AI, also when it is on this Mac.
        let isOurs = isLocal && writer.map { $0.id == LLMProvider.local.id } != false
        Section {
            Picker(selection: Binding(get: { isOurs }, set: choose)) {
                Text(tr("This Mac")).tag(true)
                Text(tr("Another AI, online or on my own server")).tag(false)
            } label: {
                Text(tr("Minutes written by"))
                Text(isLocal ? tr("Nothing of the meeting leaves this Mac.") : tr("The transcript goes to \(model.settings.writer?.name ?? "") each time minutes are written."))
            }
            .pickerStyle(.radioGroup)
            if !isOurs { OnlineWriter(model: model) }
            if model.settings.writers.count > 1 {
                Text(tr("More than one AI is switched on under Advanced. Choosing here leaves only one.")).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func choose(local: Bool) {
        if local { return model.settings.write(with: LLMProvider.local.id) }
        let online = model.settings.providers.filter { !$0.isLocal }
        model.settings.write(with: (online.first(where: model.isReady(writer:)) ?? online.first)?.id ?? "")
    }
}

private struct AutomaticSection: View {
    @Bindable var model: AppModel

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { model.settings.autoProcess != .never }, set: { model.settings.autoProcess = $0 ? .afterStop : .never })) {
                Text(tr("Write the minutes after every meeting"))
                if let online = model.settings.writer, !online.isLocal {
                    Text(tr("Sends every transcript to \(online.name) without asking again. Waits while you are in a call."))
                } else { Text(tr("By itself, and never while you are in another call.")) }
            }
            if model.settings.autoProcess != .never {
                Picker(tr("Start"), selection: $model.settings.autoProcess) {
                    Text(tr("Right away")).tag(AppSettings.AutoProcess.afterStop)
                    Text(tr("When the Mac is plugged in")).tag(AppSettings.AutoProcess.onPower)
                }
            }
        }
    }
}

private struct StyleSection: View {
    @Bindable var model: AppModel

    var body: some View {
        Section(tr("Content")) {
            SpokenLanguages(model: model)
            Picker(tr("Write the minutes in"), selection: $model.settings.minutesLanguage) {
                Text(tr("Language of Quorum")).tag("")
                Divider()
                ForEach(AppSettings.spokenLanguages.sorted { L10n.name(of: $0) < L10n.name(of: $1) }, id: \.self) { Text(L10n.name(of: $0)).tag($0) }
            }
            Picker(selection: $model.settings.minutesKind) {
                Text(tr("The AI chooses")).tag(MinutesKind?.none)
                Divider()
                ForEach(MinutesKind.allCases, id: \.self) { Text($0.name).tag(MinutesKind?.some($0)) }
            } label: {
                Text(tr("Kind of minutes"))
                Text(tr("Shown above the minutes, where one click changes it for that meeting."))
            }
            if model.settings.minutesKind == .own || !model.settings.minutesPrompt.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(tr("My own prompt"))
                    TextField(tr("My own prompt"), text: $model.settings.minutesPrompt,
                              prompt: Text(tr("e.g. Only risks and open decisions, the most urgent first")), axis: .vertical).labelsHidden().lineLimit(3...10)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("Also for every kind"))
                TextField(tr("Also for every kind"), text: $model.settings.minutesInstructions, prompt: Text(tr("e.g. Always name the Jira ticket of a task")), axis: .vertical)
                    .labelsHidden().lineLimit(2...6)
            }
        }
    }
}

// MARK: - An online writer

extension LLMProvider {
    /// Where the service hands out keys.
    var keyPage: URL? {
        ["gemini": "https://aistudio.google.com/apikey", "openai": "https://platform.openai.com/api-keys", "anthropic": "https://console.anthropic.com/settings/keys",
         "groq": "https://console.groq.com/keys", "openrouter": "https://openrouter.ai/keys", "deepseek": "https://platform.deepseek.com/api_keys"][id].flatMap(URL.init)
    }
}

/// Service, key, model, a test and what a meeting costs. Choosing a service makes it the writer.
struct OnlineWriter: View {
    @Bindable var model: AppModel

    private var current: LLMProvider? { model.settings.writer.flatMap { $0.id == LLMProvider.local.id && $0.isLocal ? nil : $0 } }

    var body: some View {
        Picker(tr("Service"), selection: Binding(get: { current?.id ?? "" }, set: use)) {
            if current == nil { Text(tr("Choose…")).tag("") }
            ForEach(services) { Text(verbatim: $0.name).tag($0.id) }
            Divider()
            Text(tr("Another service, by its address…")).tag(Self.other)
        }
        if let current, let i = model.settings.providers.firstIndex(where: { $0.id == current.id }) {
            if !LLMProvider.templates.contains(where: { $0.id == current.id }) {
                TextField(tr("Name"), text: $model.settings.providers[i].name)
                ServiceAddress(provider: $model.settings.providers[i]).id(current.id)
            }
            if current.kind != .ollama {
                KeyField(account: current.id, label: current.keyLabel, source: current.keyPage.map { (current.name, $0) }, model: model).id(current.id)
            }
            ModelField(model: model, provider: $model.settings.providers[i])
            if !current.model.isEmpty { LabeledContent(tr("Cost of an hour's meeting")) { Text(cost(current)).foregroundStyle(.secondary) } }
            WriterTest(model: model, provider: current).id(current)
        }
    }

    /// What the user has, and what they could add.
    private var services: [LLMProvider] {
        let mine = model.settings.providers.filter { !$0.isLocal || $0.id == current?.id }
        return mine + LLMProvider.templates.filter { t in !t.isLocal && !mine.contains { $0.id == t.id } }
    }

    private static let other = "+"

    private func use(_ id: String) {
        if id == Self.other {
            let new = LLMProvider.another
            model.settings.providers.append(new)
            return model.settings.write(with: new.id)
        }
        if !model.settings.providers.contains(where: { $0.id == id }), let new = services.first(where: { $0.id == id }) { model.settings.providers.append(new) }
        model.settings.write(with: id)
    }

    private func cost(_ provider: LLMProvider) -> String {
        guard let price = Prices.hour(provider) else { return tr("Not known, see the price list of the service") }
        let amount = price < 0.01 ? tr("less than \(money(0.01))") : tr("about \(money(price))")
        return "\(amount) (\(Prices.asOf.formatted(Date.FormatStyle(locale: L10n.locale).month(.wide).year())))"
    }

    private func money(_ usd: Double) -> String { usd.formatted(.currency(code: "USD").precision(.fractionLength(2)).locale(L10n.locale)) }
}

/// Writes minutes of a made-up meeting, which proves the key, the model and the form of the answer at once.
struct WriterTest: View {
    let model: AppModel
    let provider: LLMProvider
    @State private var work: Task<Void, Never>?
    /// A call or a meeting being written up has the models first.
    @State private var isHeld = false
    @State private var result: (isGood: Bool, text: String)?

    var body: some View {
        LabeledContent {
            HStack {
                if work != nil { ProgressView().controlSize(.small) }
                Button(tr("Test"), action: test).disabled(work != nil || !model.isReady(writer: provider))
            }
        } label: {
            if let result { Verdict(isGood: result.isGood, text: result.text).textSelection(.enabled) } else if isHeld {
                Text(tr("Paused until your call ends")).foregroundStyle(.secondary)
            } else {
                Text(tr("Test with a made-up meeting")).foregroundStyle(.secondary)
            }
        }
        .onDisappear { work?.cancel() }
    }

    private func test() {
        result = nil
        work = Task {
            do {
                let sample = Handover.sample, provider = provider, brief = MinutesWriter.Brief(language: model.settings.minutesLanguage)
                let key = provider.kind == .ollama ? "" : try Keychain.key(provider.id, at: provider.keyPlace, model.settings)
                let write: @Sendable () async throws -> MinutesRun = {
                    let tunnel = provider.sshHost.isEmpty ? nil : try await Tunnel(to: provider.baseURL, via: provider.sshHost)
                    let server = provider.kind == .ollama ? try await OllamaServer.start(for: provider) : nil
                    defer { withExtendedLifetime((tunnel, server)) {} }
                    return try await LLMClient().writeMinutes(provider, key: key, baseURL: tunnel?.baseURL, transcript: sample.transcript!,
                                                              meeting: sample.meeting, brief: brief)
                }
                let run = provider.isLocal ? try await ModelQueue.shared.run(waiting: { held in Task { @MainActor in isHeld = held } }, write) : try await write()
                result = (true, tr("Works: “\(run.minutes.title)” in \(Int(max(1, run.seconds))) s"))
            } catch { if !Task.isCancelled { result = (false, error.localizedDescription) } }
            isHeld = false
            work = nil
        }
    }
}

extension LLMProvider {
    /// A service of the user's own choice, to be filled in.
    static var another: LLMProvider { .init(name: tr("New AI"), kind: .openAI, baseURL: "", model: "") }

    var keyLabel: String { needsKey ? tr("API key") : tr("API key, if the server asks for one") }
}

/// Which API a service speaks and where, with the whole address that comes of it.
struct ServiceAddress: View {
    @Binding var provider: LLMProvider

    var body: some View {
        Picker(tr("Type of API"), selection: $provider.kind) { ForEach(LLMProvider.Kind.allCases, id: \.self) { Text(verbatim: $0.name).tag($0) } }
        AddressField(title: tr("Address"), text: $provider.baseURL, prompt: provider.kind.example)
        EndpointNote(address: provider.baseURL, endpoint: provider.endpoint)
    }
}

/// Where requests to an address really go, or that they cannot.
struct EndpointNote: View {
    let address: String, endpoint: URL?

    var body: some View {
        if let endpoint {
            Text(tr("Requests go to \(endpoint.absoluteString.removingPercentEncoding ?? endpoint.absoluteString)")).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
        } else {
            let text = address.isEmpty ? tr("The type and the address are in the documentation of the service. Most speak the first type.")
                : tr("Enter a whole address that begins with https://. Plain http:// is only for this Mac and your own network.")
            Text(text).font(.caption).foregroundStyle(address.isEmpty ? AnyShapeStyle(.secondary) : AnyShapeStyle(Ink.warning)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// An address counts when it is entered: on Return, or when the field is left. A half typed one would be asked for its models, and
/// decides which host gets the key.
struct AddressField: View {
    let title: String
    @Binding var text: String
    var prompt: String?
    @State private var typed: String?
    @FocusState private var focused: Bool

    var body: some View {
        TextField(title, text: Binding(get: { typed ?? text }, set: { typed = $0 }), prompt: prompt.map { Text(verbatim: $0) })
            .focused($focused).onSubmit(enter).onChange(of: focused) { if !focused { enter() } }.onDisappear(perform: enter)
    }

    private func enter() {
        guard let new = typed?.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        typed = nil
        if new != text { text = new }
    }
}

/// The model of an online AI, picked from the list the service gives for the key.
struct ModelField: View {
    let model: AppModel
    @Binding var provider: LLMProvider
    @State private var models: [String] = []
    @State private var problem: String?

    var body: some View {
        LabeledContent {
            HStack {
                TextField(tr("Model"), text: $provider.model, prompt: Text(tr("Chosen once the key is saved"))).labelsHidden()
                Menu {
                    ForEach(models, id: \.self) { name in Button(name) { provider.model = name } }
                    if models.isEmpty { Text(problem ?? tr("Save the API key first")) }
                } label: { Image(systemName: "chevron.up.chevron.down") }
                    .menuIndicator(.hidden).fixedSize().accessibilityLabel(tr("Choose…"))
            }
        } label: {
            Text(tr("Model"))
            if let problem { Text(problem).foregroundStyle(Ink.warning) }
        }
        .task(id: [provider.id, provider.kind.rawValue, provider.baseURL, provider.sshHost, "\(model.keys.changes)"]) { await load() }
    }

    private func load() async {
        let asked = provider
        // A host only SSH reaches has no list.
        guard asked.sshHost.isEmpty, asked.endpoint != nil, !asked.needsKey || model.keys.has(asked.id) else { return (models, problem) = ([], nil) }
        do {
            models = try await LLMClient().models(asked, key: Keychain.key(asked.id, at: asked.keyPlace, model.settings))
            problem = nil
            if provider.id == asked.id, provider.model.isEmpty, let first = Prices.suggested(asked.id, from: models) { provider.model = first }
        } catch {
            models = []
            problem = Task.isCancelled ? nil : error.localizedDescription
        }
    }
}
