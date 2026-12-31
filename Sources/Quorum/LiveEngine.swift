import Foundation
import QuorumCore
import TranscribeCpp
import os

/// Sound on its way from the recorder to the live engine. The recorder hands over and goes on; what nobody fetches in time is dropped,
/// so a stuck engine costs neither the recording nor memory.
final class LiveFeed: Sendable {
    struct Piece { var mine: Bool, samples: [Int16], time: Double }
    private struct State { var pieces: [Piece] = [], count = 0 }
    private static let most = sampleRate * 40
    private let state = OSAllocatedUnfairLock(initialState: State())

    func put(_ samples: [Int16], mine: Bool, at time: Double) {
        state.withLock { s in
            s.pieces.append(Piece(mine: mine, samples: samples, time: time))
            s.count += samples.count
            guard s.count > Self.most else { return }
            // Half at once, so that a full feed does not move its list for every new piece.
            var gone = 0
            while s.count > Self.most / 2 {
                s.count -= s.pieces[gone].samples.count
                gone += 1
            }
            s.pieces.removeFirst(gone)
        }
    }

    func take() -> [Piece] {
        state.withLock { s in
            defer { s = State() }
            return s.pieces
        }
    }

    /// Seconds waiting, of the side that waits longer.
    var backlog: Double {
        state.withLock { s in s.pieces.first.map { first in s.pieces.last!.time - first.time } ?? 0 }
    }
}

/// Listens to a running recording with the light speech model: about every second to the phrase being said, once more when it ends.
/// Works on its own queue with low priority, holds the model only while it runs, and never touches the recording.
final class LiveEngine: @unchecked Sendable {
    struct Setup: Sendable {
        /// As `LocalSpeech.phrases` takes it.
        var model: URL
        var languages: [String]
        var keywords: [Keyword]
        var people: [Person]
    }

    struct Heard: Sendable {
        var mine: Bool, text: String, t0: Double, t1: Double, ended: Bool
        /// Somebody remembered, by the sound of the phrase.
        var name: String?
    }

    enum Event: Sendable {
        case loading, on, resting(LivePace.Rest), heard([Heard]), failed(String)
    }

    let feed = LiveFeed()
    private let queue = DispatchQueue(label: "quorum.live", qos: .utility)
    private let wake = DispatchSemaphore(value: 0)
    private let stopped = OSAllocatedUnfairLock(initialState: false)
    private let token = CancellationToken()
    private let setup: Setup
    private let clock: @Sendable () -> Double
    private let report: @Sendable (Event) -> Void

    /// `clock` tells the seconds since the recording began, as the feed counts them.
    init(_ setup: Setup, clock: @escaping @Sendable () -> Double, report: @escaping @Sendable (Event) -> Void) {
        self.setup = setup
        self.clock = clock
        self.report = report
    }

    func start() { queue.async { [self] in run() } }

    /// Returns at once; the model leaves memory when the run in progress has ended.
    func stop() {
        stopped.withLock { $0 = true }
        token.cancel()
        wake.signal()
    }

    /// Returns when the model is out of memory after `stop`.
    func ended() async { await withCheckedContinuation { done in queue.async { done.resume() } } }

    private var isStopped: Bool { stopped.withLock { $0 } }

    /// The voice detector is cheap and looks this often, so that the end of a phrase is noticed soon.
    private static let tick = 0.3

    private func run() {
        var pace = LivePace(), ear: Ear?, resting: LivePace.Rest?, lastRun = 0.0
        while !isStopped {
            let began = clock(), info = ProcessInfo.processInfo
            pace.check(began, .init(lowPower: info.isLowPowerModeEnabled, heat: info.thermalState.rawValue), backlog: feed.backlog)
            if let rest = pace.rest {
                if resting != rest { report(.resting(rest)) }
                resting = rest
                ear = nil
                _ = feed.take()
                _ = wake.wait(timeout: .now() + 1)
                continue
            }
            do {
                if ear == nil {
                    report(.loading)
                    ear = try Ear(setup, token)
                    resting = nil
                    report(.on)
                }
                let due = began - lastRun >= pace.interval
                if due { lastRun = began }
                let heard = try autoreleasepool { try ear!.listen(to: feed.take(), now: clock(), current: due) }
                if !heard.isEmpty { report(.heard(heard)) }
            } catch {
                if !isStopped { report(.failed(error.localizedDescription)) }
                return
            }
            let work = clock() - began
            pace.worked(work, of: max(Self.tick, work))
            if work < Self.tick { _ = wake.wait(timeout: .now() + Self.tick - work) }
        }
    }
}

/// The models of the live engine and what they have heard so far; used by one thread.
private final class Ear {
    private struct Side {
        var phrases = LivePhrases()
        let detector: VadSession
        /// End of the current phrase at the last run, so that silence is not transcribed again.
        var done = 0
    }

    private let model: any PhraseModel
    private var gate = EchoGate()
    private var sides: [Bool: Side]
    private let languages: [String], fixer: KeywordFixer, people: [Person]
    private var amounts: [String: Double] = [:]
    private lazy var voices = people.isEmpty ? nil : try? VoiceprintModel()

    init(_ setup: LiveEngine.Setup, _ token: CancellationToken) throws {
        model = try LocalSpeech.phrases(setup.model, token)
        let detector = try LocalSpeech.detector()
        sides = [true: Side(detector: try detector.vadSession(threads: 1)), false: Side(detector: try detector.vadSession(threads: 1))]
        languages = setup.languages
        fixer = KeywordFixer(setup.keywords)
        people = setup.people
    }

    /// Every phrase that ended is transcribed; the ones still being said only when `current` is true.
    func listen(to pieces: [LiveFeed.Piece], now: Double, current: Bool) throws -> [LiveEngine.Heard] {
        var ended: [Bool: [LivePhrases.Phrase]] = [:]
        // The others first here too: the gate compares the microphone with what they said a moment ago.
        for piece in pieces.filter({ !$0.mine }) + pieces.filter(\.mine) {
            if sides[piece.mine]!.phrases.missing(before: piece.time) > LivePhrases.hole { ended[piece.mine, default: []] += jump(piece.mine, to: piece.time) }
            let sound = sides[piece.mine]!.phrases.add(piece.samples, at: piece.time)
            var values = try sides[piece.mine]!.detector.streamFeed(Wav.floats(sound)).probs
            sides[piece.mine]!.phrases.frames(values.count) { i, samples, frame in
                if !piece.mine { gate.others(samples, frame: frame) } else if gate.isEcho(samples, frame: frame) { values[i] = 0 }
            }
            ended[piece.mine, default: []] += sides[piece.mine]!.phrases.hear(values)
        }
        var out: [LiveEngine.Heard] = []
        // The others first: their words tell what is echo in the microphone.
        for mine in [false, true] {
            // An app that stops playing sends nothing at all.
            if sides[mine]!.phrases.missing(before: now) > LivePhrases.hole { ended[mine, default: []] += jump(mine, to: now - 0.5) }
            for phrase in ended[mine] ?? [] { out.append(try hear(phrase, mine, ended: true)) }
            guard current, let phrase = sides[mine]!.phrases.current, phrase.end - sides[mine]!.done > sampleRate / 3 else { continue }
            sides[mine]!.done = phrase.end
            out.append(try hear(phrase, mine, ended: false))
        }
        return out
    }

    private func jump(_ mine: Bool, to time: Double) -> [LivePhrases.Phrase] {
        sides[mine]!.detector.streamReset()
        return sides[mine]!.phrases.jump(to: time)
    }

    private func hear(_ phrase: LivePhrases.Phrase, _ mine: Bool, ended: Bool) throws -> LiveEngine.Heard {
        let sound = phrase.audio
        var text = ""
        let main = languages.count > 1 ? amounts.max { $0.value < $1.value }?.key ?? languages[0] : languages.first
        if languages.count > 1, phrase.audio.count >= sampleRate * 5 / 2 {
            text = try model.text(of: sound, in: nil)
            if !TextLanguage.fits(text, languages) { text = try model.text(of: sound, in: main) }
        } else {
            // Too short to tell the language by.
            text = try model.text(of: sound, in: main)
        }
        if ended, languages.count > 1 { for (language, share) in TextLanguage.shares(text) where languages.contains(language) { amounts[language, default: 0] += share * Double(text.count) } }
        text = fixer.fix(Turns.words(of: text, t0: phrase.t0, t1: phrase.t1)).map(\.text).joined(separator: " ")
        return .init(mine: mine, text: text, t0: phrase.t0, t1: phrase.t1, ended: ended, name: ended && !mine ? name(phrase) : nil)
    }

    private func name(_ phrase: LivePhrases.Phrase) -> String? {
        let seconds = phrase.t1 - phrase.t0
        guard seconds >= Voiceprint.minimum, let vector = try? voices?.vector(of: phrase.audio) else { return nil }
        return people.recognise([VoiceSample(meeting: "", speaker: "", seconds: seconds, vector: vector)]).values.first?.name
    }
}
