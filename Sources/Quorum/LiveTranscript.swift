import QuorumCore
import SwiftUI

/// What is being said right now, as far as the light live engine hears it. The transcript of the meeting is made after it ends.
@MainActor @Observable
final class LiveTranscript {
    typealias Line = LiveLine

    enum State: Equatable { case off, loading, on, paused(String) }

    /// Everybody on the other side whose name is not known.
    static let others = Speaker.remote(1)

    var state = State.off
    var lines: [Line] = []

    @ObservationIgnored private var engine: LiveEngine?
    /// The one stopped last, which may still hold its model for a moment.
    @ObservationIgnored private(set) var last: LiveEngine?
    @ObservationIgnored private var round = 0
    @ObservationIgnored private var board = LiveBoard()
    /// Names on the other side, with the speaker each one is.
    @ObservationIgnored private var speakers: [String: String] = [:]
    @ObservationIgnored private var speaking: (Double, Double) -> String? = { _, _ in nil }
    @ObservationIgnored private var named: (String, String) -> Void = { _, _ in }

    /// Everybody on the other side without a name is one voice here, which is not "Speaker 1".
    static func name(of speaker: String, in names: [String: String]) -> String {
        if let name = names[speaker], !name.isEmpty { return name }
        return speaker == Speaker.me ? tr("You") : speaker == others ? tr("Others") : tr("Speaker \(speaker.dropFirst())")
    }

    /// Follows `recorder`. `speaking` tells who the call showed as talking between two moments, `named` hears of every new name.
    func start(_ setup: LiveEngine.Setup, _ recorder: Recorder, speaking: @escaping (Double, Double) -> String?, named: @escaping (String, String) -> Void) {
        let feed = start(setup, clock: { [weak recorder] in recorder?.elapsed ?? 0 }, speaking: speaking, named: named)
        recorder.listen { feed.put($1, mine: $0 == "mic", at: $2) }
    }

    /// The same without a recorder; the caller fills the feed.
    func start(_ setup: LiveEngine.Setup, clock: @escaping @Sendable () -> Double, speaking: @escaping (Double, Double) -> String?,
               named: @escaping (String, String) -> Void) -> LiveFeed {
        engine?.stop()
        self.speaking = speaking
        self.named = named
        state = .loading
        round += 1
        let engine = LiveEngine(setup, clock: clock) { [weak self, round] event in
            // In order, which separate tasks would not promise. An engine that was stopped has nothing more to say.
            DispatchQueue.main.async { MainActor.assumeIsolated { if let self, self.round == round { self.take(event) } } }
        }
        self.engine = engine
        engine.start()
        return engine.feed
    }

    /// The lines stay to be read.
    func stop(_ recorder: Recorder? = nil) {
        recorder?.listen(nil)
        if let engine {
            engine.stop()
            last = engine
        }
        engine = nil
        round += 1
        board.close()
        lines = board.lines
        state = .off
    }

    /// Why nothing can be shown yet.
    func wait(_ reason: String) { state = .paused(reason) }

    /// Before the next recording.
    func clear() {
        board = LiveBoard()
        lines = []
        speakers = [:]
    }

    private func take(_ event: LiveEngine.Event) {
        switch event {
        case .loading: state = .loading
        case .on: state = .on
        case .resting(let rest):
            board.close()
            lines = board.lines
            state = .paused(rest.reason)
        case .failed(let reason):
            engine = nil
            board.close()
            lines = board.lines
            state = .paused(tr("The live transcript stopped, the recording goes on: \(reason)"))
        case .heard(let phrases):
            for p in phrases {
                board.put(p.text, mine: p.mine, speaker: p.mine ? Speaker.me : speaker(p), t0: p.t0, t1: p.t1, ended: p.ended)
            }
            let new = board.lines
            if new != lines { lines = new }
        }
    }

    private func speaker(_ p: LiveEngine.Heard) -> String {
        guard let name = speaking(p.t0, p.t1) ?? p.name else { return Self.others }
        if let known = speakers[name] { return known }
        let new = Speaker.remote(speakers.count + 2)
        speakers[name] = new
        named(new, name)
        return new
    }
}

private extension LivePace.Rest {
    var reason: String {
        switch self {
        case .battery: tr("Paused while Low Power Mode is on")
        case .heat: tr("Paused until this device has cooled down")
        case .behind: tr("Paused for a moment, this device is busy")
        }
    }
}
