import Foundation

/// What to do with calls on one service without asking first.
public enum CallRule: String, Codable, Sendable { case never, always }

/// What the floating panel shows and when it changes by itself. It knows no clock, no screen and no sound: the app passes in the
/// time and what happened, and does what `handle` returns.
public struct PanelState: Equatable, Sendable {
    public enum Face: Equatable, Sendable {
        /// A call began; does the user want to record it?
        case offer(Call)
        /// What "always record" means, before it is turned on.
        case explain(Call)
        /// A call of a service that is always recorded; the countdown can be cancelled.
        case starting(Call)
        case recording
        /// The call is over, the recording is not.
        case ended
        case saved(String)
        /// A link asks to record; a web page can open one as well.
        case requested
        /// Nothing is recorded, although the user thinks so or wanted it. Stays until it is dismissed.
        case failed(String)
    }

    /// How much of a recording is on the screen.
    public enum Form: String, Codable, Sendable { case small, open, tab, menuBar }

    public enum Event: Equatable, Sendable {
        case call(Call?, CallRule?)
        case started, failed(String), stopped(String)
        case record, askRecord, never, askAlways, always
        case askStop, stop
        /// The way out of whatever is asked now, always without losing sound: "Not now", "Keep recording", "Close".
        case cancel
        case open, shrink, hide(Form), show
        /// The pointer or the keyboard is on the panel.
        case attention(Bool)
        /// Somebody speaks, on either side.
        case speech
        case tick
    }

    public enum Action: Equatable, Sendable { case record, stop }

    public struct Countdown: Equatable, Sendable {
        public let length: Double
        fileprivate var end: Double
        /// What was left when the user's attention stopped it.
        fileprivate var held: Double?
        public func left(at now: Double) -> Double { held ?? max(end - now, 0) }
    }

    public static let offerTime = 12.0, explainTime = 45.0, startTime = 5.0, savedTime = 8.0, confirmTime = 5.0, stopTime = 20.0
    /// Silence after the end of a call before the recording may stop by itself.
    public static let silence = 8.0
    /// People who talk on after the call are asked after this long, without a countdown.
    public static let talkingOn = 60.0
    /// The second click of a double click never confirms.
    public static let doubleClick = 0.5
    /// After the pointer left, nothing vanishes at once.
    static let grace = 3.0

    public private(set) var face: Face?
    public private(set) var form: Form
    public private(set) var countdown: Countdown?
    /// The stop button was clicked once and asks for the second click.
    public private(set) var isConfirming = false
    public private(set) var isRecording = false
    /// Stretches the time to read and answer, for people who use VoiceOver.
    public var patience = 1.0

    private var call: Call?
    private var rule: CallRule?
    /// The call the user answered or let pass; learning its name later must not ask again.
    private var answered: String?
    /// What a hidden panel comes back as.
    private var before = Form.small
    private var hasAttention = false
    private var confirmingSince = 0.0
    private var callEnded: Double?
    private var lastSpeech = 0.0

    public init(form: Form = .small) { self.form = form }

    /// A call that runs and is not recorded; the menu bar offers it for as long as it lasts.
    public var callToRecord: Call? { isRecording || rule == .never ? nil : call }

    public var isVisible: Bool { face != nil && !(face == .recording && form == .menuBar) }
    public var isHidden: Bool { form == .tab || form == .menuBar }

    /// Whether time alone can change something.
    public var needsClock: Bool { countdown != nil || callEnded != nil }

    public mutating func handle(_ event: Event, at now: Double) -> Action? {
        switch event {
        case .call(let new, let rule): callChanged(new, rule, now)
        case .started:
            isRecording = true
            answered = call?.bundleID
            callEnded = nil
            show(.recording)
        case .failed(let reason):
            isRecording = false
            answered = call?.bundleID
            callEnded = nil
            show(.failed(reason))
        case .stopped(let id):
            isRecording = false
            answered = call?.bundleID
            callEnded = nil
            show(.saved(id), for: Self.savedTime * patience, now)
        case .record:
            // The card stays while macOS asks for the microphone.
            countdown = nil
            return isRecording ? nil : .record
        case .askRecord:
            // A countdown that records by itself is a question already.
            if case .starting? = face { break }
            if !isRecording { show(.requested, for: Self.offerTime * patience, now) }
        case .never:
            rule = .never
            letPass()
        case .askAlways:
            if let call = callToRecord { show(.explain(call), for: Self.explainTime * patience, now) }
        case .always:
            rule = .always
            countdown = nil
            return isRecording ? nil : .record
        case .askStop:
            guard isRecording, !isConfirming else { break }
            if isHidden { change(before) }
            face = .recording
            isConfirming = true
            confirmingSince = now
            count(Self.confirmTime * patience, now)
        case .stop:
            guard isRecording, !isConfirming || now - confirmingSince >= Self.doubleClick else { break }
            isConfirming = false
            countdown = nil
            return .stop
        case .cancel: cancel(now)
        case .open: change(.open)
        case .shrink: change(.small)
        case .show: if isHidden { change(before) }
        case .hide(let place): hide(place)
        case .attention(let on): attention(on, now)
        case .speech:
            lastSpeech = now
            if face == .ended { countdown = nil }
        case .tick: return tick(now)
        }
        return nil
    }

    private mutating func callChanged(_ new: Call?, _ rule: CallRule?, _ now: Double) {
        let old = call
        call = new
        self.rule = rule
        guard let new else {
            answered = nil
            if isRecording {
                if old != nil {
                    callEnded = now
                    lastSpeech = now
                }
            } else if isAsking { show(nil) }
            return
        }
        if isRecording {
            callEnded = nil
            if face == .ended { show(.recording) }
        } else if answered != new.bundleID {
            switch (face, rule) {
            case (_, .never): if isAsking { show(nil) }
            case (.starting, .always): face = .starting(new)
            case (_, .always): show(.starting(new), for: Self.startTime, now)
            case (.failed, nil): break
            case (.offer(let shown), nil) where shown.bundleID == new.bundleID: face = .offer(new)
            case (.explain(let shown), nil) where shown.bundleID == new.bundleID: face = .explain(new)
            case (_, nil): show(.offer(new), for: Self.offerTime * patience, now)
            }
        }
    }

    private var isAsking: Bool {
        switch face {
        case .offer, .explain, .starting: true
        default: false
        }
    }

    private mutating func cancel(_ now: Double) {
        switch face {
        case .offer, .starting: letPass()
        case .explain(let call): show(.offer(call), for: Self.offerTime * patience, now)
        case .ended:
            callEnded = nil
            show(.recording)
        case .saved, .requested, .failed: show(nil)
        case .recording:
            isConfirming = false
            countdown = nil
        case nil: break
        }
    }

    private mutating func letPass() {
        answered = call?.bundleID
        if isAsking { show(nil) }
    }

    private mutating func hide(_ place: Form) {
        switch face {
        case .offer, .explain: letPass()
        case .saved, .requested, .failed: show(nil)
        case .recording: change(place)
        // What starts or stops a recording by itself stays in sight.
        case .starting, .ended, nil: break
        }
    }

    private mutating func change(_ new: Form) {
        if isConfirming {
            isConfirming = false
            countdown = nil
        }
        if !isHidden { before = form }
        form = new
    }

    private mutating func attention(_ on: Bool, _ now: Double) {
        guard on != hasAttention else { return }
        hasAttention = on
        guard var c = countdown, waits else { return }
        if on { c.held = c.left(at: now) } else if let held = c.held {
            c.end = now + max(held, Self.grace)
            c.held = nil
        }
        countdown = c
    }

    /// A pointer that happens to lie there must not keep a call unrecorded or a recording running.
    private var waits: Bool {
        switch face {
        case .starting, .ended, .recording: false
        default: true
        }
    }

    private mutating func tick(_ now: Double) -> Action? {
        if let countdown, countdown.left(at: now) <= 0 {
            self.countdown = nil
            switch face {
            case .offer, .explain: letPass()
            case .starting: return .record
            case .ended: return .stop
            case .saved, .requested: show(nil)
            case .recording: isConfirming = false
            case .failed, nil: break
            }
        }
        guard let callEnded, !isConfirming else { return nil }
        let isQuiet = now - lastSpeech >= Self.silence
        if face == .recording, isQuiet || now - callEnded >= Self.talkingOn { show(.ended) }
        if face == .ended, isQuiet, countdown == nil { count(Self.stopTime, now) }
        return nil
    }

    private mutating func show(_ new: Face?, for seconds: Double? = nil, _ now: Double = 0) {
        face = new
        isConfirming = false
        countdown = nil
        if let seconds { count(seconds, now) }
    }

    private mutating func count(_ seconds: Double, _ now: Double) {
        countdown = Countdown(length: seconds, end: now + seconds, held: hasAttention && waits ? seconds : nil)
    }
}

/// What the levels of the two sides say, ten times a second.
public struct SoundWatch: Sendable {
    private var loud: [Bool] = []
    private var micHeard: Double?

    public init() {}

    /// Speech fills most of a second; a key, a click or a cough does not.
    public private(set) var isSpeech = false
    /// Even a silent room gives a working microphone some noise. Nothing at all means that it is muted or unplugged.
    public private(set) var micIsDead = false

    public mutating func update(mic: Float, system: Float, at now: Double) {
        loud.append(max(mic, system) > 0.03)
        if loud.count > 10 { loud.removeFirst() }
        isSpeech = loud.count(where: { $0 }) >= 5
        if mic > 0.0003 || micHeard == nil { micHeard = now }
        micIsDead = now - micHeard! >= 15
    }
}
