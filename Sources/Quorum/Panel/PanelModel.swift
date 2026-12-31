import AppKit
import QuorumCore
import SwiftUI

/// Runs `PanelState` with a real clock, and keeps what the views of the panel share. The window follows through `shapeChanged`.
@MainActor @Observable
final class PanelModel {
    private(set) var state: PanelState
    /// Where the card sits; the window sets it.
    var spot = PanelSpot()
    /// While the card is dragged over an edge: letting go hides it there.
    var isTucking = false
    /// What is typed so far; hiding the panel must not lose it.
    var note = ""
    /// The menu bar asked for the note field.
    var wantsNote = false
    private(set) var micIsDead = false
    /// What the recorder has to say.
    var recorderWarning: RecordingWarning?
    var transcriptHeight = UserDefaults.quorum.object(forKey: "panelHeight") as? Double ?? 170 {
        didSet { UserDefaults.quorum.set(transcriptHeight, forKey: "panelHeight") }
    }

    /// The parts of the state that change what the card looks like; a countdown that ticks is not one of them.
    struct Shape: Equatable {
        var face: PanelState.Face?
        var form: PanelState.Form
        var isConfirming: Bool
    }
    var shape: Shape { .init(face: state.isVisible ? state.face : nil, form: state.form, isConfirming: state.isConfirming) }

    @ObservationIgnored var act: (PanelState.Action) -> Void = { _ in }
    @ObservationIgnored var shapeChanged: () -> Void = {}
    /// The size of the card, whenever it changes.
    @ObservationIgnored var measured: (CGSize) -> Void = { _ in }
    /// How far the pointer went since the button went down.
    @ObservationIgnored var dragged: (_ way: CGSize, _ ended: Bool) -> Void = { _, _ in }
    @ObservationIgnored var isDragging = false
    /// On the screen, so that it does not move with the window. The tour has a pointer of its own.
    @ObservationIgnored var pointer: () -> CGPoint = { NSEvent.mouseLocation }
    @ObservationIgnored var hasAttention: () -> Bool = { false }
    /// Gives the panel the keyboard, only after the user asked for it.
    @ObservationIgnored var takeKeyboard: () -> Void = {}
    /// The keys that record, as they are set now.
    @ObservationIgnored var shortcut = Shortcut.standard.label
    @ObservationIgnored var clock: () -> Double = { ProcessInfo.processInfo.systemUptime }
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var sound = SoundWatch()

    init() {
        state = PanelState(form: UserDefaults.quorum.string(forKey: "panelForm").flatMap(PanelState.Form.init) ?? .small)
    }

    func send(_ event: PanelState.Event) {
        let before = shape
        var new = state
        new.patience = NSWorkspace.shared.isVoiceOverEnabled ? 4 : 1
        let action = new.handle(event, at: clock())
        if new != state { state = new }
        if event == .started {
            sound = SoundWatch()
            micIsDead = false
            note = ""
        }
        if shape != before {
            UserDefaults.quorum.set(state.form.rawValue, forKey: "panelForm")
            shapeChanged()
            if shape.face != before.face { announce() }
            if shape.isConfirming, !before.isConfirming, NSWorkspace.shared.isVoiceOverEnabled {
                AccessibilityNotification.Announcement(tr("Press \(shortcut) again to stop and save.")).post()
            }
        }
        runClock()
        if let action { act(action) }
    }

    private func runClock() {
        guard state.needsClock != (timer != nil) else { return }
        timer?.invalidate()
        timer = nil
        guard state.needsClock else { return }
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.send(.attention(self.hasAttention()))
                self.send(.tick)
            }
        }
        // An open menu must not hold the countdowns.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func hear(_ levels: Recorder.Levels, at elapsed: Double) {
        sound.update(mic: levels.mic, system: levels.system, at: elapsed)
        if sound.micIsDead != micIsDead { micIsDead = sound.micIsDead }
        if sound.isSpeech, state.needsClock { send(.speech) }
    }

    /// The one thing wrong with the running recording: a silent side, or a full disk.
    var warning: RecordingWarning? { recorderWarning ?? (micIsDead ? .init(place: .mine, text: tr("Your microphone gives no sound")) : nil) }

    func drag(_ way: CGSize, ended: Bool) {
        isDragging = true
        dragged(way, ended)
        // The button under the pointer hears of the release in the same moment.
        if ended { Task { isDragging = false } }
    }

    /// A click on something that can also be dragged.
    func click(_ event: PanelState.Event) { if !isDragging { send(event) } }

    func writeNote() {
        wantsNote = true
        send(.show)
        send(.open)
        takeKeyboard()
    }

    /// Escape: one step back, never the end of a recording.
    func stepBack() {
        if state.face == .recording, !state.isConfirming { send(.shrink) } else { send(.cancel) }
    }

    /// The card never takes the focus, so VoiceOver has to be told what it asks.
    private func announce() {
        guard NSWorkspace.shared.isVoiceOverEnabled else { return }
        let text: String? = switch state.face {
        case .offer(let call): tr("\(call.title ?? call.service). Press \(shortcut) to record, or use Quorum in the menu bar.")
        case .starting(let call): tr("\(call.title ?? call.service). Recording starts in a few seconds. Cancel in the menu bar.")
        case .recording: tr("Quorum is recording")
        case .ended: tr("The call has ended. The recording stops by itself. Keep it going in the menu bar.")
        case .saved: tr("Recording saved")
        case .requested: tr("A link wants to record")
        case .failed(let reason): reason
        case .explain, nil: nil
        }
        if let text { AccessibilityNotification.Announcement(text).post() }
    }
}

extension AppModel {
    func neverRecord(_ call: Call) {
        settings.callRules[call.service] = .never
        panel.send(.never)
    }

    func alwaysRecord(_ call: Call) {
        settings.callRules[call.service] = .always
        panel.send(.always)
    }

    func hidePanel() { panel.send(.hide(settings.hidesToTab ? .tab : .menuBar)) }
}
