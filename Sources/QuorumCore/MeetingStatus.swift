import Foundation

/// The one line under the title of a meeting: what happened, what is going on, what failed with the one button that fixes it,
/// and where it went. Made from plain facts, so the wording is tested without the app.
public struct MeetingStatus: Equatable, Sendable {
    public enum Tone: Sendable { case idle, recording, working, done, problem }

    /// The one thing to do about it.
    public enum Action: Equatable, Sendable {
        case writeMinutes, stop, tryAgain, setUpSpeech, setUpWriter, retry(output: String)

        public var title: String {
            switch self {
            case .writeMinutes: tr("Write minutes")
            case .stop: tr("Stop")
            case .tryAgain: tr("Try again")
            case .setUpSpeech, .setUpWriter: tr("Set up…")
            case .retry: tr("Retry")
            }
        }
    }

    /// A place the minutes went to, or did not get to.
    public struct Place: Equatable, Identifiable, Sendable {
        public enum State: Equatable, Sendable { case sending, sent, failed }
        public var id: String
        public var name: String
        public var state: State
        public var link: String?
        /// What the service answered, or when it is tried again.
        public var detail: String?

        public init(id: String, name: String, state: State, link: String? = nil, detail: String? = nil) {
            self.id = id
            self.name = name
            self.state = state
            self.link = link
            self.detail = detail
        }

        public var text: String {
            switch state {
            case .sending: tr("Sending to \(name)")
            case .sent: link == nil ? tr("Sent to \(name)") : tr("Open in \(name)")
            case .failed: tr("\(name): not sent")
            }
        }
    }

    public struct Facts: Sendable {
        public var meeting: Meeting
        /// The step that runs now, in words, and how far it is.
        public var stage: String?
        public var fraction: Double?
        public var secondsLeft: Double?
        /// Who made the transcript and the minutes in use, and whether that happened on this Mac; nil when unknown.
        public var transcriptBy: String?
        public var transcriptOnMac: Bool?
        public var minutesBy: String?
        public var minutesOnMac: Bool?
        /// Names of everything that can transcribe and write, as they stand before the colon of a problem.
        public var engines: [String] = []
        public var writers: [String] = []
        public var speechReady = true
        public var writerReady = true
        /// It will be written up by itself, but not now.
        public var waitsFor: Automation.Reason?
        public var places: [Place] = []

        public init(_ meeting: Meeting) { self.meeting = meeting }
    }

    public var tone: Tone
    public var text: String
    /// The reason of a failure as the service gave it, and smaller things worth knowing.
    public var detail: String?
    public var fraction: Double?
    public var places: [Place]
    public var action: Action?

    public init(_ facts: Facts) {
        let meeting = facts.meeting
        places = facts.places
        fraction = nil
        detail = nil
        let retry = facts.places.first { $0.state == .failed }.map { Action.retry(output: $0.id) }

        if let stage = facts.stage {
            tone = .working
            var parts = [stage]
            if let fraction = facts.fraction { parts.append(fraction.formatted(.percent.precision(.fractionLength(0)).locale(L10n.locale))) }
            if let left = facts.secondsLeft { parts.append(Self.left(left)) }
            text = parts.joined(separator: " · ")
            fraction = facts.fraction
            action = .stop
            return
        }

        // A problem reads "Name: reason" when one engine, writer or output failed, and is a sentence when the whole run did.
        var failure: (text: String, reason: String?, action: Action)?
        var minor: [String] = []
        for problem in meeting.problems {
            let (source, reason) = Self.parts(problem)
            if let source, facts.writers.contains(source) {
                if meeting.minutesID == nil, failure == nil {
                    failure = (tr("The minutes could not be written."), reason, facts.writerReady ? .tryAgain : .setUpWriter)
                } else if meeting.minutesID != nil { minor.append(problem) }
            } else if let source, facts.engines.contains(source) {
                if meeting.transcriptID == nil {
                    failure = (tr("The transcript could not be made."), reason, facts.speechReady ? .tryAgain : .setUpSpeech)
                } else { minor.append(problem) }
            } else if let source, facts.places.contains(where: { $0.name == source }) {
                // Said by the place itself.
            } else if source == nil, meeting.transcriptID == nil {
                failure = (problem, nil, facts.speechReady ? .tryAgain : .setUpSpeech)
            } else {
                minor.append(problem)
            }
        }
        // What the recording misses is said whatever became of it afterwards.
        let gaps = meeting.gaps.map(\.text)
        func lines(_ list: [String]) -> String? { list.isEmpty ? nil : list.joined(separator: "\n") }
        if let failure {
            tone = .problem
            text = failure.text
            detail = lines([failure.reason].compactMap(\.self) + gaps)
            action = failure.action
            return
        }

        if let reason = facts.waitsFor {
            tone = .idle
            text = reason.text
            detail = lines(gaps)
            action = reason == .models ? .setUpSpeech : .writeMinutes
            return
        }

        func by(_ name: String?, _ onMac: Bool?, _ plain: (String) -> String, _ here: (String) -> String, _ online: (String) -> String) -> String? {
            guard let name else { return nil }
            return switch onMac {
            case true?: here(name)
            case false?: online(name)
            case nil: plain(name)
            }
        }
        if meeting.minutesID != nil {
            tone = .done
            text = by(facts.minutesBy, facts.minutesOnMac, { tr("Minutes by \($0)") }, { tr("Minutes by \($0) on this Mac") }, { tr("Minutes by \($0), online") })
                ?? tr("Minutes written")
            action = retry
        } else if meeting.transcriptID != nil {
            tone = .done
            text = by(facts.transcriptBy, facts.transcriptOnMac, { tr("Transcript by \($0)") }, { tr("Transcript by \($0) on this Mac") },
                      { tr("Transcript by \($0), online") }) ?? tr("Transcribed")
            text += " · " + tr("no minutes yet")
            action = retry ?? (facts.writerReady ? .writeMinutes : .setUpWriter)
        } else {
            tone = .idle
            text = tr("Recorded, not written up yet")
            action = facts.speechReady ? .writeMinutes : .setUpSpeech
        }
        detail = lines(gaps + minor)
    }

    /// "Ollama: no connection" to who and why. A sentence with a colon of its own has no source.
    static func parts(_ problem: String) -> (source: String?, reason: String) {
        guard let colon = problem.range(of: ": "), problem[..<colon.lowerBound].count <= 40 else { return (nil, problem) }
        return (String(problem[..<colon.lowerBound]), String(problem[colon.upperBound...]))
    }

    /// The state of a meeting in the list, where it takes the place of the names. Nil when there is nothing to say.
    public static func brief(_ meeting: Meeting, isRecording: Bool, stage: String?, fraction: Double?) -> (text: String, tone: Tone)? {
        if isRecording { return (tr("recording"), .recording) }
        if let stage {
            let percent = fraction.map { " " + $0.formatted(.percent.precision(.fractionLength(0)).locale(L10n.locale)) } ?? ""
            return (stage + percent, .working)
        }
        if !meeting.problems.isEmpty {
            if meeting.transcriptID == nil { return (tr("not transcribed"), .problem) }
            if meeting.minutesID == nil { return (tr("no minutes"), .problem) }
            return (tr("needs a look"), .problem)
        }
        if meeting.state != .processed { return (tr("not written up yet"), .idle) }
        return nil
    }

    /// From how long a step has run and how far it is. Nil until there is enough to go by.
    public static func secondsLeft(elapsed: Double, fraction: Double) -> Double? {
        guard elapsed >= 3, fraction >= 0.05, fraction < 1 else { return nil }
        return elapsed * (1 - fraction) / fraction
    }

    static func left(_ seconds: Double) -> String {
        seconds < 50 ? tr("less than a minute left") : tr("about \(Int((seconds / 60).rounded(.up))) min left")
    }
}

/// How long a meeting took, in words: "42 min", "1 h 6 min". A clock reading ("01:06") looks like a time of day.
public func length(inWords seconds: Double) -> String {
    let s = Int(max(seconds, 0).rounded())
    if s < 60 { return tr("\(s) s") }
    let minutes = (s + 30) / 60
    if minutes < 60 { return tr("\(minutes) min") }
    return minutes % 60 == 0 ? tr("\(minutes / 60) h") : tr("\(minutes / 60) h \(minutes % 60) min")
}

extension Meeting {
    /// The others in the meeting who have a name, for the list.
    public var namedOthers: [String] {
        speakerNames.filter { $0.key != Speaker.me && !$0.value.isEmpty }.sorted { $0.key < $1.key }.map(\.value)
    }
}
