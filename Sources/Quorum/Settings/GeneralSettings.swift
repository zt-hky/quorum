import QuorumCore
import SwiftUI

struct GeneralSettings: View {
    @Bindable var model: AppModel

    var body: some View {
        Form {
            Section {
                LanguagePicker(model: model)
                LoginSwitch(model: model)
                ShortcutField(model: model)
            }
            Section(tr("When a call starts")) {
                Toggle(isOn: $model.settings.detectCalls) {
                    Text(tr("Show a card when I join a call"))
                    Text(tr("Sees only that the microphone is in use, and hears nothing until you record."))
                }
                .help(tr("Works in the browser, Teams, Zoom, Slack, FaceTime, Zalo and others."))
                CallRows(model: model)
            }
            Section(tr("Names")) {
                ExtensionRows(model: model)
                Toggle(tr("Take names from browser tabs"), isOn: $model.settings.readTabs)
                    .help(tr("Safari, Chrome and browsers built on Chrome. macOS asks the first time."))
                Toggle(tr("Take names from Calendar"), isOn: Permissions.calendarSwitch(model))
                    .help(tr("Names a recording after the event that is on."))
            }
            Section(tr("While recording")) {
                Toggle(isOn: $model.settings.liveTranscript) {
                    Text(tr("Live transcript"))
                    Text(tr("Uses a light model (\(size(model.models.wanted(.live).bytes))) on this Mac."))
                }
                .help(tr("It steps back when the Mac is busy, hot or saving its battery."))
                PanelSettings(model: model)
            }
            Section {
                LabeledContent(tr("Set-up")) { Button(tr("Set up again…"), action: model.openSetup) }
                    .help(tr("Check the sound, the models and how calls are noticed."))
            }
        }.formStyle(.grouped)
    }
}

/// What is recorded without asking: Google Meet by a switch, the other services in a list that stays closed until wanted.
struct CallRows: View {
    @Bindable var model: AppModel
    @State var isOpen = false
    private static let meet = MeetingTab.googleMeet

    var body: some View {
        let hasExtension = model.settings.meetNames && model.meet.isConnected
        Toggle(isOn: Binding(get: { model.settings.recordsMeet(withExtension: model.meet.isConnected) },
                             set: { model.settings.setRule($0 ? .always : nil, for: Self.meet) })) {
            Text(tr("Record Google Meet by itself"))
            Text(tr("Starts five seconds after you join; you can cancel."))
        }
        .help(hasExtension ? tr("Your browser extension tells Quorum when you join.")
            : tr("macOS asks once for each browser whether Quorum may read its tabs. The browser extension works too."))
        DisclosureGroup(isExpanded: $isOpen) {
            ForEach(services, id: \.self) { service in
                Picker(service, selection: rule(service)) {
                    Text(tr("Ask")).tag(CallRule?.none)
                    Text(tr("Always record")).tag(CallRule?.some(.always))
                    Text(tr("Never ask")).tag(CallRule?.some(.never))
                }
            }
            Text(tr("For a call in a browser, Quorum also needs to read its tabs, or the browser extension."))
                .font(.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            // Two lines at most: the name and what is set.
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("Other apps and services"))
                Text(summary).font(.small).foregroundStyle(.secondary)
            }
        }
    }

    /// Those with a rule of their own that are not in the list, such as a browser, are listed too.
    private var services: [String] {
        let rules = model.settings.callRules
        let others = rules.keys.filter { !CallApp.services.contains($0) && ($0 != Self.meet || rules[$0] == .never) }.sorted()
        return others + CallApp.services
    }

    private var summary: String {
        let rules = model.settings.callRules.filter { $0.key != Self.meet || $0.value == .never }
        func names(_ rule: CallRule) -> String { rules.filter { $0.value == rule }.keys.sorted().joined(separator: ", ") }
        let parts = [names(.always).isEmpty ? nil : tr("Always: \(names(.always))"), names(.never).isEmpty ? nil : tr("Never: \(names(.never))")].compactMap(\.self)
        return parts.isEmpty ? tr("Quorum asks each time.") : parts.joined(separator: " · ")
    }

    private func rule(_ service: String) -> Binding<CallRule?> {
        Binding(get: { model.settings.callRules[service] }, set: { model.settings.setRule($0, for: service) })
    }
}

private struct LoginSwitch: View {
    let model: AppModel
    @State private var isOn = LoginItem.isOn

    var body: some View {
        Toggle(tr("Open Quorum at login"), isOn: $isOn)
            .help(tr("So the card can appear whenever you join a call."))
            .onChange(of: isOn) { isOn = LoginItem.set(isOn, model) }
    }
}

/// The two switches of the set-up; Settings has them among others.
struct CallSwitches: View {
    @Bindable var model: AppModel

    var body: some View {
        // The text above the switches already says that nothing is heard.
        Toggle(tr("Show a card when I join a call"), isOn: $model.settings.detectCalls)
            .help(tr("Works in the browser, Teams, Zoom, Slack, FaceTime, Zalo and others."))
        LoginSwitch(model: model)
    }
}

// MARK: - Shortcut

/// Click, press the new keys, done.
private struct ShortcutField: View {
    @Bindable var model: AppModel
    @State private var listening: Any?
    @State private var problem: String?

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                if model.settings.shortcut != .standard, listening == nil { Button(tr("Reset")) { take(.standard) }.buttonStyle(TextButton()) }
                Button { listening == nil ? listen() : stop() } label: {
                    Text(listening == nil ? model.settings.shortcut.label : tr("Press the keys…")).monospacedDigit().frame(minWidth: 96)
                }
                .accessibilityLabel(tr("Shortcut to record and stop")).accessibilityValue(model.settings.shortcut.label).accessibilityHint(tr("Click, then press the new keys"))
            }
        } label: {
            Text(tr("Shortcut to record and stop"))
            if let problem { Text(problem).foregroundStyle(Ink.warning) } else if HotKey.isTaken {
                Text(tr("Another app has taken this shortcut. Choose a different one.")).foregroundStyle(Ink.warning)
            }
        }
        .help(tr("Works in every app."))
        .onDisappear(perform: stop)
    }

    private func listen() {
        problem = nil
        HotKey.pause()
        listening = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            MainActor.assumeIsolated { press(event) }
            return nil
        }
    }

    private func stop() {
        guard let listening else { return }
        NSEvent.removeMonitor(listening)
        self.listening = nil
        HotKey.resume()
    }

    private func press(_ event: NSEvent) {
        let flags = event.modifierFlags, code = Int(event.keyCode)
        let modifiers = [(NSEvent.ModifierFlags.control, Shortcut.Modifiers.control), (.option, .option), (.shift, .shift), (.command, .command)]
            .reduce(into: Shortcut.Modifiers()) { if flags.contains($1.0) { $0.insert($1.1) } }
        // Escape alone gives up.
        if code == 53, modifiers.isEmpty { return stop() }
        let key = Shortcut.name(ofKey: code) ?? event.characters(byApplyingModifiers: [])?.uppercased() ?? ""
        let new = Shortcut(code: code, modifiers: modifiers, key: key)
        guard new.isUsable else { return problem = tr("Add ⌃ or ⌘, so that the shortcut does not get in the way of typing.") }
        stop()
        take(new)
    }

    private func take(_ new: Shortcut) {
        if HotKey.use(new) {
            model.settings.shortcut = new
            problem = nil
        } else { problem = tr("\(new.label) is taken by macOS or another app.") }
    }
}

// MARK: - Browser extension

/// The names of the people in web calls: a switch, how to add the extension, and what it sees.
struct ExtensionRows: View {
    let model: AppModel

    var body: some View {
        Toggle(isOn: Binding(get: { model.settings.meetNames }, set: { on in
            model.settings.meetNames = on
            if on { model.installExtension() }
        })) {
            Text(tr("Speaker names in web calls"))
            Text(tr("A browser extension tells who is speaking in Meet, Teams and Zoom."))
        }
        .help(tr("Works in Chrome, Dia, Arc, Edge and Brave."))
        if model.settings.meetNames {
            if model.meet.isConnected { ExtensionStatus(meet: model.meet) } else {
                LabeledContent {
                    Button(tr("Show folder")) { NSWorkspace.shared.activateFileViewerSelecting([model.extensionFolder]) }
                } label: {
                    Text(tr("Add it to your browser"))
                    Text(tr("Open chrome://extensions, turn on Developer mode, drag the folder in."))
                }
            }
        }
    }
}

/// One line on what the extension sees, and everything about it that can be sent along with a report.
private struct ExtensionStatus: View {
    let meet: MeetLink

    var body: some View {
        let health = meet.health
        let knowsMe = health.map { meet.knowsName(in: $0.service) } ?? false
        // A problem of a call that is over says little about the next one, except for an old extension.
        let problem = health?.problem(knowsMe: knowsMe).flatMap { meet.call != nil || $0 == .oldExtension ? $0 : nil }
        LabeledContent {
            if let health {
                Button(tr("Copy diagnosis")) {
                    let app = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(health.diagnosis(app: app, browser: meet.browser, knowsMe: knowsMe), forType: .string)
                }
                .help(tr("Numbers and versions only, no names and nothing said"))
            }
        } label: { Verdict(isGood: problem == nil, text: line(health, problem)) }
    }

    private func line(_ health: CallHealth?, _ problem: CallHealth.Problem?) -> String {
        if problem == .oldExtension { return tr("The extension in your browser is an old one. Reload it once at chrome://extensions.") }
        guard let health, meet.call != nil else {
            return health?.version.map { tr("Extension \($0) connected") } ?? tr("Extension connected")
        }
        switch problem {
        case .noPeople: return tr("\(health.service): no participants found. The page may have changed; copy the diagnosis and report it.")
        case .noNames: return tr("\(health.service): the names on the page cannot be read. Copy the diagnosis and report it.")
        case .noSelf: return tr("\(health.service): your own name was not found. Open the participants panel or your account menu once.")
        case .noVoices: return tr("\(health.service): no sign yet of who speaks. Turn on captions in the call, or keep its tab in sight.")
        case .oldExtension, nil:
            let speaking = meet.speaking.isEmpty ? tr("nobody speaking") : tr("\(meet.speaking.joined(separator: ", ")) speaking")
            return tr("\(health.service): \(meet.people.count) people seen, \(speaking)")
        }
    }
}
