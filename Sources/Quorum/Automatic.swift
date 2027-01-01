import Foundation
import QuorumCore

/// Minutes that are written without being asked, and never while the user is in another call.
extension AppModel {
    /// This Mac at this moment.
    var mac: Capability { .here(onPower: Power.onAC) }

    private var verdict: Automation.Verdict {
        let isReady = !setup.isRunning && !readyEngines.isEmpty
        return Automation.verdict(settings.autoProcess, inCall: inCall, modelsReady: isReady, on: mac)
    }

    /// Why a finished recording has no minutes yet.
    func waitsFor(_ id: String) -> Automation.Reason? {
        guard waiting.contains(id), jobs[id] == nil, case .wait(let reason) = verdict else { return nil }
        return reason
    }

    /// For a meeting that just arrived, recorded or imported.
    func arrived(_ id: String) {
        announce(id, .recorded)
        processByItself(id)
    }

    /// As the settings have it: now, when the Mac is ready for it, or not at all.
    func processByItself(_ id: String) {
        guard verdict != .never else { return }
        waiting.insert(id)
        processWaiting()
    }

    /// Asked again whenever a call, the power or a download changes.
    func processWaiting() {
        guard verdict == .start else { return }
        // "When plugged in" also catches up on what was recorded while the app was closed.
        // A continuation that was not joined waits for the user's answer.
        let late = settings.autoProcess == .onPower ? meetings.filter { $0.waitsForPower && $0.continues == nil }.map(\.id) : []
        for id in waiting.union(late) where jobs[id] == nil && id != recordingID {
            waiting.remove(id)
            guard let meeting = meeting(id) else { continue }
            automatic.insert(id)
            // The transcript may be there already, when the app was closed in between.
            processWithDefaults(id, engines: meeting.transcriptID == nil ? nil : [], byItself: true)
        }
    }

    /// Writes the minutes of a meeting again, as `choice` says when the user made one.
    func rewrite(_ id: String, as choice: MinutesChoice?, by writer: String) {
        update(id) {
            if let choice { $0.choose(choice) }
            // Another AI writes when the one of these minutes is gone, and its minutes are the ones asked for.
            if !$0.uses(minutesBy: writer) { $0.minutesPicked = false }
        }
        process(id, engines: [], writers: [writer])
    }
}
