import AppKit
import QuorumCore
import SwiftUI

/// Always says whether a recording runs, also when the panel is hidden.
struct MenuBarLabel: View {
    let model: AppModel

    var body: some View {
        let _ = model.settings.appLanguage
        if model.panel.state.isRecording {
            let time = clock(Double(model.live.seconds)), warning = model.panel.warning
            HStack {
                Image(nsImage: warning == nil ? Self.recording : Self.warning)
                Text(time).monospacedDigit()
            }.accessibilityElement(children: .ignore).accessibilityLabel(tr("Quorum is recording") + ", \(time)" + (warning.map { ". " + $0.text } ?? ""))
        } else if let job = model.currentJob {
            HStack {
                Image(systemName: "waveform")
                Text(job.fraction.map { "\(Int($0 * 100))%" } ?? "…").monospacedDigit()
            }.accessibilityElement(children: .ignore).accessibilityLabel("Quorum, \(job.stage)")
        } else if let call = model.panel.state.callToRecord {
            Image(systemName: "record.circle").accessibilityLabel(tr("Quorum can record \(call.service)"))
        } else {
            Image(systemName: "waveform").accessibilityLabel("Quorum")
        }
    }

    // The menu bar draws symbols in its own colour; only an image that is no template stays red.
    private static let recording = colored("record.circle.fill", .systemRed), warning = colored("exclamationmark.triangle.fill", .systemOrange)

    private static func colored(_ symbol: String, _ color: NSColor) -> NSImage {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular).applying(.init(paletteColors: symbol.hasPrefix("record") ? [.white, color] : [color])))!
        image.isTemplate = false
        return image
    }
}

struct MenuBarItems: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let _ = model.settings.appLanguage
        let state = model.panel.state
        if state.isRecording { recording(state) } else if let call = state.callToRecord { offer(call, state) } else {
            Button(tr("Record meeting")) { model.startRecording() }.keyboardShortcut(model.settings.shortcut.inMenus)
        }
        Divider()
        ForEach(model.meetings.filter { model.jobs[$0.id] != nil }) { meeting in
            if let job = model.jobs[meeting.id] { Button("\(meeting.title): \(job.stage)\(job.fraction.map { " \(Int($0 * 100))%" } ?? "")") { open(meeting.id) } }
        }
        ForEach(model.meetings.filter { $0.id != model.recordingID && model.jobs[$0.id] == nil }.prefix(5)) { meeting in
            Button(meeting.title) { open(meeting.id) }
        }
        Divider()
        Button(tr("Open Quorum")) { open(nil) }
        Button(tr("Settings…")) {
            openSettings()
            NSApp.activate()
        }
        Button(tr("Quit Quorum")) { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    @ViewBuilder private func recording(_ state: PanelState) -> some View {
        Text([tr("Recording, \(clock(Double(model.live.seconds)))"), model.meeting(model.recordingID)?.title].compactMap { $0 }.joined(separator: " · "))
        if let warning = model.panel.warning { Text("⚠︎ \(warning.text)") }
        // Opening the menu is the first of the two clicks.
        Button(tr("Stop recording")) { model.stopRecording() }.keyboardShortcut(model.settings.shortcut.inMenus)
        if state.face == .ended { Button(tr("Keep recording")) { model.panel.send(.cancel) } }
        Button(tr("Add a note…")) { model.panel.writeNote() }.keyboardShortcut("n")
        if state.isHidden {
            Button(tr("Show panel")) {
                let byKeyboard = NSApp.currentEvent?.type == .keyDown || NSWorkspace.shared.isVoiceOverEnabled
                model.panel.send(.show)
                if byKeyboard { model.panel.takeKeyboard() }
            }
        } else {
            Button(tr("Hide panel")) { model.hidePanel() }
        }
    }

    @ViewBuilder private func offer(_ call: Call, _ state: PanelState) -> some View {
        Text(call.title.map { "\($0) · \(call.service)" } ?? tr("In a call on \(call.service)"))
        Button(tr("Record this call")) { model.startRecording() }.keyboardShortcut(model.settings.shortcut.inMenus)
        if case .starting = state.face { Button(tr("Do not record this call")) { model.panel.send(.cancel) } }
        if model.settings.callRules[call.service] == nil {
            Button(tr("Always record \(call.service)…")) { model.panel.send(.askAlways) }
            Button(tr("Never ask for \(call.service)")) { model.neverRecord(call) }
        }
    }

    private func open(_ id: String?) {
        if let id { model.selection = id }
        openWindow(id: "main")
        NSApp.activate()
    }
}

private extension AppModel {
    /// One meeting is processed at a time; the others wait without a number.
    var currentJob: Job? { jobs.values.first { $0.fraction != nil } ?? jobs.values.first }
}

private extension Shortcut {
    /// Shown beside the menu item; nil for the few keys a menu cannot name.
    var inMenus: KeyboardShortcut? {
        let names: [(Modifiers, EventModifiers)] = [(.control, .control), (.option, .option), (.shift, .shift), (.command, .command)]
        let held = names.reduce(into: EventModifiers()) { if modifiers.contains($1.0) { $0.insert($1.1) } }
        if let number = key.wholeMatch(of: #/F(\d{1,2})/#).flatMap({ Int($0.1) }), let scalar = UnicodeScalar(NSF1FunctionKey + number - 1) {
            return KeyboardShortcut(KeyEquivalent(Character(scalar)), modifiers: held)
        }
        guard Shortcut.name(ofKey: code) == nil, let letter = key.lowercased().first else { return nil }
        return KeyboardShortcut(KeyEquivalent(letter), modifiers: held)
    }
}
