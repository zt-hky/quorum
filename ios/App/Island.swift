import ActivityKit
import QuorumCore
import UIKit

/// The Live Activity of the meeting that is recorded or worked on.
@MainActor
final class Island {
    private var activity: Activity<MeetingActivity>?
    private var state = MeetingActivity.ContentState(start: .now)
    /// Updates go out one after the other, in order.
    private var line: Task<Void, Never>?
    private var loudest: Float = 0
    private var ticks = 0
    private var sent = Date.distantPast
    private var askedAt = Date.distantPast

    /// Without this for so long, iOS says that the app is gone.
    private static let patience = 60.0

    var meeting: String? { activity?.attributes.meeting }

    /// Before the microphone opens: from the background iOS allows it only with a Live Activity. Throws when the user has switched them off.
    func begin(_ meeting: String) throws {
        end()
        state = .init(start: .now)
        activity = try Activity.request(attributes: MeetingActivity(meeting: meeting, language: L10n.language), content: content)
        (loudest, ticks, sent) = (0, 0, .now)
    }

    /// Those of an app that did not live to end them.
    func clear() {
        for old in Activity<MeetingActivity>.activities where old.id != activity?.id { Task { await old.end(nil, dismissalPolicy: .immediate) } }
    }

    // MARK: Recording

    /// Ten times a second.
    func hear(_ level: Float, _ warning: String?, _ elapsed: Double, _ words: () -> String) {
        guard activity != nil, state.phase == .recording else { return }
        loudest = max(loudest, level)
        ticks += 1
        if ticks.isMultiple(of: 3) {
            // Quiet speech must be seen too.
            state.levels = state.levels.suffix(MeetingWave.most - 1) + [UInt8(min(loudest.squareRoot(), 1) * 100)]
            loudest = 0
        }
        let forgets = state.asks && askedAt.timeIntervalSinceNow < -8
        if forgets { state.asks = false }
        // Nobody sees it while the app itself is in front.
        let pause = UIApplication.shared.applicationState == .active ? 20.0 : 2
        guard forgets || warning != state.warning || sent.timeIntervalSinceNow < -pause else { return }
        state.warning = warning
        state.words = words()
        let start = Date.now.addingTimeInterval(-elapsed)
        // The clock would jump by a hair each time.
        if abs(start.timeIntervalSince(state.start)) > 1 { state.start = start }
        send()
    }

    func mark(_ stars: Int) { change { $0.stars = stars } }

    func ask(_ asks: Bool) {
        askedAt = .now
        change { $0.asks = asks }
    }

    // MARK: Afterwards

    func work(_ meeting: String, _ stage: String, _ fraction: Double) {
        guard self.meeting == meeting else { return }
        let isNew = state.phase != .working || state.stage != stage
        guard isNew || sent.timeIntervalSinceNow < -2 else { return }
        change { ($0.phase, $0.stage, $0.fraction) = (.working, stage, max($0.phase == .recording ? 0 : $0.fraction ?? 0, fraction)) }
    }

    /// iOS is about to stop the app, which has to hear first that this is on the screen.
    func wait() async {
        guard activity != nil, state.phase == .working else { return }
        change { $0.phase = .waiting }
        await line?.value
    }

    func end() {
        guard let activity else { return }
        self.activity = nil
        let before = line
        line = Task {
            await before?.value
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    // MARK: -

    private func change(_ change: (inout MeetingActivity.ContentState) -> Void) {
        guard activity != nil else { return }
        change(&state)
        send()
    }

    /// What was saved does not grow old, and work without news for a minute is no fault.
    private var content: ActivityContent<MeetingActivity.ContentState> {
        .init(state: state, staleDate: state.phase == .recording ? .now.addingTimeInterval(Self.patience) : nil, relevanceScore: 100)
    }

    private func send() {
        guard let activity else { return }
        sent = .now
        let before = line, content = content
        line = Task {
            await before?.value
            await activity.update(content)
        }
    }

    #if DEBUG
        /// For the pictures: the state of a recording, and an alert, which opens the Dynamic Island.
        func pretend(_ new: MeetingActivity.ContentState) async {
            state = new
            await activity?.update(content, alertConfiguration: .init(title: "Quorum", body: "Quorum", sound: .default))
        }
    #endif
}
