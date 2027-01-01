import QuorumCore
import SwiftUI

/// The places minutes go to, each with a page of its own.
struct OutputsPage: View {
    @Environment(PhoneModel.self) private var model
    @State private var opened: String?

    var body: some View {
        List {
            Section {
                ForEach(model.settings.outputs) { row(model.binding($0)) }
                Menu {
                    Section(tr("On this iPhone")) {
                        add(tr("Apple Notes")) { .appleNotes }
                        add(tr("Apple Reminders")) { .appleReminders }
                        add(tr("Markdown folder")) { .markdownFolder }
                    }
                    Section(tr("Services")) {
                        add("Notion") { .notion }
                        ForEach(Preset.allCases.filter { $0 != .webhook }, id: \.self) { preset in add(preset.name) { .http(preset) } }
                    }
                    Section(tr("Your own")) {
                        add(tr("Custom API request")) { .http(.webhook) }
                    }
                } label: { Label(tr("Add output"), systemImage: "plus").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect) }
            } footer: { Text(tr("Minutes go only where you add an output and switch it on.")) }
        }
        .navigationTitle(tr("Where minutes go")).navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $opened) { OutputPage(id: $0) }
    }

    /// `output` is made at the tap, so that every one gets its own ID.
    private func add(_ title: String, _ output: @escaping () -> Output) -> some View {
        Button(title) { opened = model.add(output()) }
    }

    private func row(_ output: Binding<Output>) -> some View {
        let o = output.wrappedValue, failure = model.deliveries.log.last { $0.output == o.id }?.error
        return HStack(spacing: 12) {
            Button { opened = o.id } label: {
                HStack(spacing: 12) {
                    Image(systemName: o.symbol).foregroundStyle(Ink.mine).frame(width: 28).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(o.name)
                        Text(failure ?? (o.isAuto ? tr("Sends by itself") : tr("Sends when you ask")))
                            .font(.subheadline).foregroundStyle(failure == nil ? Ink.quiet : Ink.warning).lineLimit(3)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            Toggle(o.name, isOn: output.isOn).labelsHidden()
        }
    }
}

extension PhoneModel {
    /// By its ID. What a list binds by place is read once more after its row is gone, which ends the app.
    func binding(_ output: Output) -> Binding<Output> {
        Binding(get: { self.settings.outputs.first { $0.id == output.id } ?? output }, set: { new in
            if let i = self.settings.outputs.firstIndex(where: { $0.id == output.id }) { self.settings.outputs[i] = new }
        })
    }

    /// Returns its ID, to open its page.
    func add(_ output: Output) -> String {
        settings.outputs.append(output)
        return output.id
    }
}

/// Everything about one output.
struct OutputPage: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var removes = false

    var body: some View {
        if let output = model.settings.outputs.first(where: { $0.id == id }) {
            form(model.binding(output))
        }
    }

    private func form(_ output: Binding<Output>) -> some View {
        let o = output.wrappedValue
        return Form {
            Section {
                TextField(tr("Name"), text: output.name)
                // Apple Notes takes a note only from the user's own hand.
                if o.kind != "notes" { Toggle(tr("Send by itself when done"), isOn: output.on(.written)) }
            } footer: {
                if o.kind == "notes" { Text(tr("With sync on, your Mac can make the note by itself, and it appears on this iPhone.")) }
            }
            switch o.kind {
            case "notion": NotionSections(output: output)
            case "notes": EmptyView()
            case "reminders":
                Section {
                    LabeledContent(tr("Reminders list")) { TextField(tr("Reminders list"), text: output.text("list"), prompt: Text(verbatim: "Quorum")).multilineTextAlignment(.trailing) }
                    Toggle(tr("Only my tasks"), isOn: output.flag("mine"))
                }
            case "folder": FolderSection(output: output)
            case "http": RequestSection(output: output)
            default: Section { Text(tr("This output needs a newer version of Quorum.")) }
            }
            if o.kind != "reminders" {
                Section(tr("What to send")) {
                    ForEach(Output.Part.allCases, id: \.self) { part in Toggle(part.title, isOn: output.sends(part)) }
                }
            }
            if let last = model.deliveries.log.last(where: { $0.output == id }) {
                Section(tr("Last result")) {
                    Text(last.error ?? tr("Sent \(last.at.long)")).foregroundStyle(last.error == nil ? Ink.quiet : Ink.warning).textSelection(.enabled)
                }
            }
            Section {
                Button(tr("Remove this output"), role: .destructive) { removes = true }
                    .confirmationDialog(tr("Remove this output?"), isPresented: $removes, titleVisibility: .visible) {
                        Button(tr("Remove this output"), role: .destructive) {
                            dismiss()
                            model.remove(o)
                        }
                    }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(o.name).navigationBarTitleDisplayMode(.inline)
    }
}

private struct NotionSections: View {
    @Environment(PhoneModel.self) private var model
    @Binding var output: Output
    @State private var work: Task<Void, Never>?
    @State private var page = NotionSignIn()
    @State private var problem: String?
    @State private var query = ""
    @State private var places: [NotionPlace]?
    @State private var check: String?

    var body: some View {
        if output.config["auth"] == "oauth" { signedIn } else { signedOut }
    }

    @ViewBuilder private var signedIn: some View {
        Section {
            LabeledContent(tr("Connected to \(output.config["workspace"] ?? "Notion")")) {
                Button(tr("Disconnect"), action: disconnect).buttonStyle(.borderless)
            }
            LabeledContent(tr("Send to")) {
                Text(output.config["placeName"] ?? tr("Nothing chosen yet")).foregroundStyle(output.config["place"] == nil ? Ink.warning : Ink.quiet)
            }
        }
        Section {
            HStack {
                TextField(tr("Search pages and databases"), text: $query).submitLabel(.search).onSubmit(search)
                if work != nil { ProgressView() } else {
                    Button(tr("Search"), systemImage: "magnifyingglass", action: search).labelStyle(.iconOnly).buttonStyle(.borderless)
                        .frame(minWidth: 44, minHeight: 44)
                }
            }
            if let places {
                if places.isEmpty { Text(tr("Nothing found")).foregroundStyle(Ink.quiet) }
                ForEach(places.prefix(8)) { place in
                    Button {
                        output.choose(place)
                        self.places = nil
                    } label: {
                        Label(place.title, systemImage: place.isDatabase ? "tablecells" : "doc.text").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            problemText
        }
    }

    private var signedOut: some View {
        Section {
            if work != nil {
                HStack {
                    ProgressView()
                    Text(tr("Waiting for Notion…")).foregroundStyle(Ink.quiet)
                    Spacer()
                    Button(tr("Cancel")) { work?.cancel() }.buttonStyle(.borderless)
                }
            } else {
                Button(tr("Sign in with Notion"), action: signIn).frame(minHeight: 44)
            }
            DisclosureGroup(tr("Use a token instead")) {
                SecretField(label: "Token", account: output.account("token"))
                TextField(tr("Page or database"), text: $output.text("parent"), prompt: Text(tr("Paste a Notion link")))
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(tr("Test connection"), action: test).disabled(work != nil)
                if let check { Text(check).font(.subheadline).foregroundStyle(Ink.quiet) }
                Text(tr("A personal access token from notion.so/developers works on every page you can open.")).font(.subheadline).foregroundStyle(Ink.quiet)
            }
            problemText
        }
    }

    @ViewBuilder private var problemText: some View {
        if let problem { Text(problem).font(.subheadline).foregroundStyle(Ink.warning).textSelection(.enabled) }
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
            defer { page.close() }
            // The listener for the answer lives on while the user fetches a code from another app.
            let time = UIApplication.shared.beginBackgroundTask { work?.cancel() }
            defer { UIApplication.shared.endBackgroundTask(time) }
            let workspace = try await model.signInToNotion(output) { url in
                Task { @MainActor in page.show(url) { work?.cancel() } }
            }
            output.connectNotion(workspace)
        }
    }

    private func disconnect() {
        run {
            // The sign-in is forgotten even when Notion could not be told.
            defer {
                output.disconnectNotion()
                places = nil
            }
            try await model.notionSession(output).disconnect()
        }
    }

    private func search() {
        run { places = try await model.notion(output).search(query) }
    }

    private func test() {
        run {
            do { check = try await output.checkNotionToken() } catch { check = error.localizedDescription }
        }
    }
}

private struct FolderSection: View {
    @Environment(PhoneModel.self) private var model
    @Binding var output: Output
    @State private var picks = false

    var body: some View {
        Section {
            Button { picks = true } label: {
                LabeledContent(tr("Folder"), value: output.config["folder"].map { URL(filePath: $0).lastPathComponent } ?? tr("Choose…"))
                    .frame(minHeight: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .fileImporter(isPresented: $picks, allowedContentTypes: [.folder]) { result in
                do { try keep(result.get()) } catch { model.alert = error.localizedDescription }
            }
            Toggle(isOn: $output.flag("frontMatter")) {
                Text(tr("Obsidian properties"))
                Text(tr("Adds date, attendees and tags on top of each file."))
            }
        }
    }

    /// A bookmark opens the folder again after the app was closed; the path is there to be shown.
    private func keep(_ folder: URL) throws {
        let isOpen = folder.startAccessingSecurityScopedResource()
        defer { if isOpen { folder.stopAccessingSecurityScopedResource() } }
        output.config["bookmark"] = try folder.bookmarkData().base64EncodedString()
        output.config["folder"] = folder.path
    }
}

/// What a ready-made request needs filled in.
private struct RequestSection: View {
    @Environment(PhoneModel.self) private var model
    @Binding var output: Output
    @State private var result: String?
    @State private var isTesting = false

    var body: some View {
        let request = output.request ?? RequestTemplate()
        Section {
            // An address that is itself the secret is asked for below.
            if !request.url.contains("{{secret.") {
                TextField(tr("Address"), text: Binding(get: { output.request?.url ?? "" }, set: { output.request?.url = $0 }), prompt: Text(verbatim: "https://…"))
                    .keyboardType(.URL).textContentType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            ForEach(request.secretNames, id: \.self) { name in
                SecretField(label: Output.label(name), account: output.account(name)) { output.config["host.\(name)"] = request.host }
            }
            ForEach(request.configNames, id: \.self) { name in
                LabeledContent(Output.label(name)) {
                    TextField(Output.label(name), text: $output.text(name)).multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }
        } footer: {
            if !request.secretNames.isEmpty { Text(tr("Kept in the Keychain of this iPhone and sent only to this service.")) }
        }
        Section {
            HStack {
                Button(tr("Send a test"), action: test).disabled(isTesting).frame(minHeight: 44)
                if isTesting {
                    Spacer()
                    ProgressView()
                }
            }
            if let result { Text(result).font(.subheadline).foregroundStyle(Ink.quiet).textSelection(.enabled) }
        }
    }

    private func test() {
        (result, isTesting) = (nil, true)
        Task {
            do { result = try await model.test(output, as: .written).error ?? tr("Delivered.") } catch { result = error.localizedDescription }
            isTesting = false
            if let result { AccessibilityNotification.Announcement(result).post() }
        }
    }
}

/// A key or token, which goes to the Keychain as it is entered and is never shown again.
private struct SecretField: View {
    @Environment(PhoneModel.self) private var model
    let label: String, account: String
    var saved: () -> Void = {}
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.subheadline).foregroundStyle(Ink.quiet)
            SecureField(model.keys.has(account) ? tr("Saved. Enter another one to replace it.") : tr("Paste it here"), text: $text)
                .textInputAutocapitalization(.never).autocorrectionDisabled().accessibilityLabel(label)
                .onChange(of: text, save)
        }
    }

    private func save() {
        let new = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty else { return }
        do {
            try Keychain.set(new, for: account)
            model.settings.keyChanged(account, saved: true)
            saved()
        } catch { model.alert = error.localizedDescription }
    }
}
