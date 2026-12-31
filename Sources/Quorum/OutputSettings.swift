import AppKit
import QuorumCore
import SwiftUI

extension Output {
    var symbol: String {
        switch kind {
        case "notion": "doc.richtext"
        case "notes": "note.text"
        case "reminders": "checklist"
        case "folder": "folder"
        case "command": "terminal"
        case "hub": "tray.and.arrow.up"
        default: "paperplane"
        }
    }
}

/// The places minutes go to, each with its own settings inside.
struct OutputList: View {
    @Bindable var model: AppModel

    var body: some View {
        Section {
            ForEach($model.settings.outputs) { $output in
                DisclosureGroup(isExpanded: Binding(get: { model.settingsOutput == output.id }, set: { model.settingsOutput = $0 ? output.id : nil })) {
                    OutputEditor(model: model, output: $output)
                } label: { row($output) }
            }
            Menu(tr("Add output")) {
                Section(tr("On this Mac")) {
                    add(tr("Apple Notes"), Output(kind: "notes", name: tr("Apple Notes"), config: ["folder": "Quorum"]))
                    add(tr("Apple Reminders"), Output(kind: "reminders", name: tr("Apple Reminders"), config: ["list": "Quorum"]))
                    add(tr("Markdown folder"), Output(kind: "folder", name: tr("Markdown folder")))
                }
                Section(tr("Services")) {
                    add("Notion", Output(kind: "notion", name: "Notion"))
                    ForEach(Preset.allCases.filter { $0 != .webhook }, id: \.self) { preset in
                        add(preset.name, Output(kind: "http", name: preset.name, leftOut: preset.leftOut, request: preset.request))
                    }
                }
                Section(tr("Your own")) {
                    add(tr("Custom API request"), Output(kind: "http", name: "Webhook", request: Preset.webhook.request))
                    add(tr("Shell command"), Output(kind: "command", name: tr("Shell command")))
                }
            }.fixedSize()
        } header: { Text(tr("Send minutes to")) } footer: {
            Text(tr("Minutes go only where you add an output and switch it on. An API request or a shell command can also be called when a recording ends or a transcript is ready."))
        }
    }

    private func add(_ title: String, _ output: Output) -> some View {
        Button(title) {
            var new = output
            // Every output gets its own ID, not the one made when the menu was drawn.
            new.id = UUID().uuidString
            model.settings.outputs.append(new)
            model.settingsOutput = new.id
        }
    }

    private func row(_ output: Binding<Output>) -> some View {
        let o = output.wrappedValue
        let last = model.deliveries.log.last { $0.output == o.id }
        return HStack(spacing: 11) {
            Image(systemName: o.symbol).foregroundStyle(Ink.mine).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(o.name)
                Text(o.isAuto ? tr("Sends by itself") : tr("Sends when you ask")).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let last {
                Image(systemName: last.error == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(last.error == nil ? Color.green : Ink.warning)
                    .help(last.error ?? tr("Last sent \(last.at.long)"))
                    .accessibilityLabel(last.error ?? tr("Last sent \(last.at.long)"))
            }
            Toggle(o.name, isOn: output.isOn).labelsHidden()
        }
    }
}

/// Everything about one output.
struct OutputEditor: View {
    let model: AppModel
    @Binding var output: Output

    var body: some View {
        TextField(tr("Name"), text: $output.name)
        if output.knowsSteps { steps } else { Toggle(tr("Send by itself when done"), isOn: on(.written)) }
        switch output.kind {
        case "notion": NotionFields(model: model, output: $output)
        case "notes":
            TextField(tr("Notes folder"), text: config("folder"), prompt: Text(verbatim: "Quorum"))
            hint(tr("macOS asks once whether Quorum may control Notes. A note you edited is kept, and a new one is made."))
        case "reminders":
            TextField(tr("Reminders list"), text: config("list"), prompt: Text(verbatim: "Quorum"))
            Toggle(tr("Only my tasks"), isOn: flag("mine"))
        case "folder":
            LabeledContent(tr("Folder")) {
                Button(output.config["folder"].map { ($0 as NSString).abbreviatingWithTildeInPath } ?? tr("Choose…"), action: chooseFolder)
            }
            Toggle(isOn: flag("frontMatter")) {
                Text(tr("Obsidian properties"))
                Text(tr("Adds date, attendees and tags on top of each file."))
            }
        case "http": RequestFields(model: model, output: $output)
        case "command":
            TextField(tr("Command"), text: config("command"), prompt: Text(verbatim: "~/bin/push-minutes \"$QUORUM_MARKDOWN\""), axis: .vertical).font(.system(size: 12, design: .monospaced))
            hint(tr("Gets JSON on stdin. File paths are in QUORUM_JSON, QUORUM_MARKDOWN, QUORUM_AUDIO_MIC and QUORUM_AUDIO_SYSTEM, the step in QUORUM_EVENT."))
        case "hub": hint(tr("Writes one JSON file per meeting to the outbox folder, for another machine to collect."))
        default: hint(tr("This output needs a newer version of Quorum."))
        }
        if output.kind != "reminders" {
            DisclosureGroup(tr("What to send")) {
                ForEach(Output.Part.allCases, id: \.self) { part in
                    Toggle(title(part), isOn: Binding(get: { output.sends(part) }, set: { on in
                        if on { output.leftOut.remove(part.rawValue) } else { output.leftOut.insert(part.rawValue) }
                    }))
                }
            }
        }
        let history = model.deliveries.log.filter { $0.output == output.id }.suffix(5).reversed()
        if !history.isEmpty {
            DisclosureGroup(tr("History")) {
                ForEach(Array(history), id: \.self) { attempt in
                    LabeledContent([attempt.at.long, attempt.step?.rawValue].compactMap(\.self).joined(separator: " · ")) {
                        Text(attempt.error ?? tr("Sent")).foregroundStyle(attempt.error == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Ink.warning)).textSelection(.enabled)
                    }.font(.caption)
                }
            }
        }
        // The hub cannot be added again from here, so it is only switched off.
        if output.kind != "hub" { Button(tr("Remove this output"), role: .destructive, action: remove) }
    }

    /// When a program behind it is called, each time with what there is by then.
    @ViewBuilder
    private var steps: some View {
        Text(tr("Call it by itself")).font(.headline)
        Toggle(isOn: on(.recorded)) {
            Text(tr("When a recording ends"))
            Text(tr("With the title, time and notes. There is no transcript yet."))
        }
        if output.kind == "http", output.events.contains(.recorded) {
            Toggle(isOn: Binding(get: { output.request?.attachesAudio == true }, set: { output.request?.attachesAudio = $0 })) {
                Text(tr("Send the recording along"))
                Text(tr("As a form with the fields payload and file, an M4A of both sides. An hour is about 14 MB."))
            }
        }
        Toggle(isOn: on(.transcribed)) {
            Text(tr("When a transcript is ready"))
            Text(tr("With the transcript, before the minutes are written."))
        }
        Toggle(isOn: on(.written)) {
            Text(tr("When the minutes are ready"))
            Text(tr("With everything chosen under “What to send”."))
        }
    }

    private func on(_ event: Output.Event) -> Binding<Bool> {
        Binding(get: { output.events.contains(event) }, set: { if $0 { output.events.insert(event) } else { output.events.remove(event) } })
    }

    private func title(_ part: Output.Part) -> String {
        switch part {
        case .summary: tr("Summary")
        case .decisions: tr("Decisions")
        case .actions: tr("To do")
        case .topics: tr("Topics")
        case .questions: tr("Open questions")
        case .notes: tr("Notes")
        case .transcript: tr("Transcript")
        }
    }

    private func config(_ key: String) -> Binding<String> {
        Binding(get: { output.config[key] ?? "" }, set: { output.config[key] = $0 })
    }

    private func flag(_ key: String) -> Binding<Bool> {
        Binding(get: { output.config[key] == "true" }, set: { output.config[key] = $0 ? "true" : nil })
    }

    private func hint(_ text: String) -> some View { Text(text).font(.caption).foregroundStyle(.secondary) }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { output.config["folder"] = url.path }
    }

    private func remove() {
        let gone = output
        for name in (gone.request?.secretNames ?? []) + (gone.kind == "notion" ? ["token"] : []) { try? Keychain.set("", for: gone.account(name)) }
        // Takes the access back at Notion too, and forgets it either way.
        if gone.kind == "notion" {
            let session = model.notionSession(gone)
            Task { [model] in
                do { try await session.disconnect() } catch { model.alert = error.localizedDescription }
            }
        }
        model.record { $0.queue.removeAll { $0.output == gone.id } }
        model.settings.outputs.removeAll { $0.id == gone.id }
    }
}

// MARK: - Notion

private struct NotionFields: View {
    let model: AppModel
    @Binding var output: Output
    @State private var work: Task<Void, Never>?
    @State private var problem: String?
    @State private var query = ""
    @State private var places: [NotionPlace]?
    @State private var check: String?

    private var signedIn: Bool { output.config["auth"] == "oauth" }

    var body: some View {
        if signedIn {
            LabeledContent(tr("Connected to \(output.config["workspace"] ?? "Notion")")) {
                Button(tr("Disconnect"), action: disconnect)
            }
            LabeledContent(tr("Send to")) {
                Text(output.config["placeName"] ?? tr("Nothing chosen yet")).foregroundStyle(output.config["place"] == nil ? AnyShapeStyle(Ink.warning) : AnyShapeStyle(.primary))
            }
            HStack {
                TextField(tr("Search pages and databases"), text: $query, prompt: Text(tr("Search pages and databases"))).labelsHidden().onSubmit(search)
                Button(tr("Search"), action: search).disabled(work != nil)
            }
            if let places {
                if places.isEmpty { Text(tr("Nothing found")).foregroundStyle(.secondary) }
                ForEach(places.prefix(8)) { place in
                    Button { choose(place) } label: {
                        Label(place.title, systemImage: place.isDatabase ? "tablecells" : "doc.text").frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
                    }.buttonStyle(.plain)
                }
            }
        } else {
            HStack {
                Button(tr("Sign in with Notion"), action: signIn).disabled(work != nil)
                if work != nil {
                    ProgressView().controlSize(.small)
                    Button(tr("Cancel")) { work?.cancel() }
                }
            }
            DisclosureGroup(tr("Use a token instead")) {
                KeyField(account: output.account("token"), label: "Token", model: model)
                TextField(tr("Page or database"), text: Binding(get: { output.config["parent"] ?? "" }, set: { output.config["parent"] = $0 }),
                          prompt: Text(tr("Paste a Notion link")))
                HStack {
                    Button(tr("Test connection"), action: test).disabled(work != nil)
                    if let check { Text(check).font(.caption).foregroundStyle(.secondary) }
                }
                Text(tr("A personal access token from notion.so/developers works on every page you can open.")).font(.caption).foregroundStyle(.secondary)
            }
        }
        if let problem { Text(problem).font(.caption).foregroundStyle(Ink.warning).textSelection(.enabled) }
    }

    private func run(_ job: @escaping @MainActor () async throws -> Void) {
        problem = nil
        work = Task {
            do { try await job() } catch { if !Task.isCancelled { problem = error.localizedDescription } }
            work = nil
        }
    }

    private func signIn() {
        run {
            // One registration serves every Notion output of this install.
            let client = Keychain.get("notion.client")
            let grant = try await OAuth().signIn(to: NotionMCP.server, name: "Quorum", clientID: client.isEmpty ? nil : client) { url in
                Task { @MainActor in NSWorkspace.shared.open(url) }
            }
            try Keychain.set(grant.clientID, for: "notion.client")
            try Keychain.set(String(decoding: JSONEncoder().encode(grant), as: UTF8.self), for: output.account("oauth"))
            output.config["auth"] = "oauth"
            output.config["workspace"] = grant.workspace
            NSApp.activate()
        }
    }

    private func disconnect() {
        run {
            // The sign-in is forgotten even when Notion could not be told.
            defer {
                for key in ["auth", "workspace", "place", "placeName", "database"] { output.config[key] = nil }
                places = nil
            }
            try await model.notionSession(output).disconnect()
        }
    }

    private func search() {
        run { places = try await model.notion(output).search(query) }
    }

    private func choose(_ place: NotionPlace) {
        output.config["place"] = place.id
        output.config["placeName"] = place.title
        output.config["database"] = place.isDatabase ? "true" : nil
        places = nil
    }

    private func test() {
        run {
            do {
                let (parent, name) = try await NotionClient().resolve(output.config["parent"] ?? "", token: Keychain.get(output.account("token")))
                if case .page = parent { check = tr("Connected. Minutes become pages inside “\(name)”.") } else { check = tr("Connected. Minutes become rows in “\(name)”.") }
            } catch { check = error.localizedDescription }
        }
    }
}

// MARK: - Custom request

private struct RequestFields: View {
    let model: AppModel
    @Binding var output: Output
    @State private var selection: TextSelection?
    @State private var shown: String?
    @State private var sending = false
    /// The step that "Test" and "Preview" stand for.
    @State private var step: Output.Event?

    private var request: Binding<RequestTemplate> {
        Binding(get: { output.request ?? RequestTemplate() }, set: { output.request = $0 })
    }

    var body: some View {
        let r = request.wrappedValue
        // An address that is itself the secret is asked for below.
        if !r.url.contains("{{secret.") { TextField(tr("Address"), text: request.url, prompt: Text(verbatim: "https://…")) }
        ForEach(r.secretNames, id: \.self) { name in
            KeyField(account: output.account(name), label: label(name), model: model) { saved in
                if saved { output.config["host.\(name)"] = r.host }
            }
        }
        ForEach(r.configNames, id: \.self) { name in
            TextField(label(name), text: Binding(get: { output.config[name] ?? "" }, set: { output.config[name] = $0 }))
        }
        if output.events.count > 1 {
            Picker(tr("Try it as"), selection: Binding(get: { tried }, set: { step = $0 })) {
                ForEach(Output.Event.allCases.filter(output.events.contains), id: \.self) { Text(verbatim: $0.rawValue) }
            }
        }
        HStack {
            Button(tr("Send a test"), action: test).disabled(sending)
            Button(tr("Preview")) { render { $0.preview } }
            Button(tr("Copy as curl")) {
                render { request in
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(request.curl, forType: .string)
                    return tr("Copied. Put your secrets in place of the names in angle brackets.")
                }
            }
            if sending { ProgressView().controlSize(.small) }
        }
        if let shown {
            ScrollView { Text(shown).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                .frame(maxHeight: 180)
        }
        DisclosureGroup(tr("Request")) {
            Picker(tr("Method"), selection: request.method) { ForEach(["POST", "PUT", "PATCH"], id: \.self) { Text(verbatim: $0) } }
            if r.url.contains("{{secret.") { TextField(tr("Address"), text: request.url) }
            ForEach(r.headers.indices, id: \.self) { i in
                HStack {
                    TextField(tr("Header"), text: header(i, \.name)).labelsHidden().frame(width: 160)
                    TextField(tr("Value"), text: header(i, \.value)).labelsHidden()
                    Button(tr("Delete"), systemImage: "trash") { request.wrappedValue.headers.remove(at: i) }.labelStyle(.iconOnly).buttonStyle(.borderless)
                }
            }
            Button(tr("Add header")) { request.wrappedValue.headers.append(.init("", "")) }
            Picker(tr("Body"), selection: request.body) {
                Text(tr("Everything as JSON")).tag("default")
                Text(tr("My JSON")).tag("json")
                Text(tr("My text")).tag("text")
            }
            if r.body != "default" {
                TextEditor(text: request.template, selection: $selection).font(.system(size: 11, design: .monospaced)).frame(height: 130)
                    .accessibilityLabel(tr("Body"))
                Menu(tr("Insert placeholder")) {
                    ForEach(RequestTemplate.placeholders, id: \.self) { name in Button("{{\(name)}}") { insert("{{\(name)}}") } }
                }.fixedSize()
                TextField(tr("Split after characters"), value: request.split, format: .number)
            }
            Toggle(isOn: request.sign) {
                Text(tr("Sign the request"))
                Text(tr("Standard Webhooks, with a secret that begins with whsec_."))
            }
            Text(tr("Write {{secret.name}} for a value kept in the Keychain, {{config.name}} for another value to fill in.")).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func header(_ i: Int, _ field: WritableKeyPath<RequestTemplate.Header, String>) -> Binding<String> {
        // A row being removed is still drawn once.
        Binding(get: { i < request.wrappedValue.headers.count ? request.wrappedValue.headers[i][keyPath: field] : "" },
                set: { if i < request.wrappedValue.headers.count { request.wrappedValue.headers[i][keyPath: field] = $0 } })
    }

    private func label(_ name: String) -> String {
        switch name {
        case "url": tr("Webhook URL")
        case "token": tr("Bot token")
        case "chat_id": tr("Chat ID")
        case "signing": tr("Signing secret")
        default: name
        }
    }

    private func insert(_ text: String) {
        var template = request.wrappedValue.template
        if case .selection(let range)? = selection?.indices, range.upperBound <= template.endIndex {
            template.replaceSubrange(range, with: text)
        } else {
            template += text
        }
        selection = nil
        request.wrappedValue.template = template
    }

    private var tried: Output.Event {
        step.flatMap { output.events.contains($0) ? $0 : nil } ?? Output.Event.allCases.last(where: output.events.contains) ?? .written
    }

    /// The made-up meeting, cut down like a real one at that step.
    private func samples(secrets: [String: String], masked: Bool = false) throws -> [Outgoing] {
        let all = Handover.sample, step = tried
        let (meeting, minutes, transcript) = output.pick(all.meeting, step == .written ? all.minutes : nil, step == .recorded ? nil : all.transcript, at: step)
        var requests = try request.wrappedValue.requests(Handover(meeting, minutes, transcript, event: step), config: output.config, secrets: secrets, masked: masked)
        if step == .recorded, request.wrappedValue.attachesAudio, !requests.isEmpty { requests[0].file = .sample }
        return requests
    }

    private func render(_ show: (Outgoing) -> String) {
        do {
            shown = try samples(secrets: [:], masked: true).first.map(show)
        } catch { shown = error.localizedDescription }
    }

    private func test() {
        sending = true
        Task {
            do {
                let r = request.wrappedValue, secrets = try model.secrets(output)
                let result = await HTTPDelivery().send(try samples(secrets: secrets), id: UUID().uuidString.lowercased(), signing: r.sign ? secrets["signing"] ?? "" : nil,
                                                       secrets: Array(secrets.values), content: .lookup)
                shown = (result.error ?? tr("Delivered.")) + "\n" + result.reply
            } catch { shown = error.localizedDescription }
            sending = false
        }
    }
}
