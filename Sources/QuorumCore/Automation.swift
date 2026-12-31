import Foundation

/// When a finished recording is processed without being asked.
public enum Automation {
    public enum Verdict: Equatable, Sendable {
        case start
        /// Goes on by itself when `Reason` is over.
        case wait(Reason)
        /// The user starts it.
        case never
    }
    public enum Reason: Equatable, Sendable {
        case call, models, power

        public var text: String {
            switch self {
            case .call: tr("The minutes are written when your call is over.")
            case .models: tr("The minutes are written when the models are downloaded.")
            case .power: tr("The minutes are written when the Mac is plugged in.")
            }
        }
    }

    /// `inCall` covers a running recording too: the next meeting needs the memory and the quiet more than the last one needs its minutes.
    public static func verdict(_ when: AppSettings.AutoProcess, inCall: Bool, modelsReady: Bool, on mac: Capability) -> Verdict {
        if when == .never { return .never }
        if inCall { return .wait(.call) }
        if !modelsReady { return .wait(.models) }
        if !mac.onPower, when == .onPower || mac.savesEnergy { return .wait(.power) }
        return .start
    }
}

/// How long a download still takes, from how it went so far.
public struct Pace: Sendable {
    private var samples: [(at: Date, done: Int64)] = []
    public init() {}

    /// Looks back this far, so that a slow start or a pause is forgotten.
    private static let window: TimeInterval = 30

    public mutating func add(_ done: Int64, at now: Date = .now) {
        // A smaller number is another download.
        if let last = samples.last, done < last.done { samples = [] }
        samples.append((now, done))
        samples.removeAll { now.timeIntervalSince($0.at) > Self.window }
    }

    /// Seconds for `rest` more bytes; nil until there is enough to go by.
    public func seconds(for rest: Int64) -> Double? {
        guard let first = samples.first, let last = samples.last, last.at.timeIntervalSince(first.at) >= 4, last.done > first.done else { return nil }
        return Double(rest) / (Double(last.done - first.done) / last.at.timeIntervalSince(first.at))
    }
}

/// Tells by the levels of one side whether something was really heard there, and not only a click.
public struct Hearing: Sendable, Equatable {
    /// Just above the noise of a quiet room.
    public static let threshold: Float = 0.012
    private var loud = 0
    public private(set) var isHeard = false
    public init() {}

    /// One value about every tenth of a second, 0...1.
    public mutating func add(_ level: Float) {
        loud = level > Self.threshold ? loud + 1 : max(loud - 1, 0)
        if loud >= 4 { isHeard = true }
    }
}
