import Foundation

/// A stretch the recording does not have, so that nothing is missing without a word.
public struct Gap: Codable, Hashable, Sendable {
    public enum Reason: String, Codable, Sendable { case microphone, system, sleep, crash, disk, write }
    public var reason: Reason
    /// Seconds in the recording where it begins.
    public var at: Double
    /// How long nothing was recorded; zero when nobody knows.
    public var seconds: Double

    public init(_ reason: Reason, at: Double, seconds: Double = 0) {
        self.reason = reason
        self.at = at
        self.seconds = seconds
    }

    public var text: String {
        let from = clock(at), long = clock(seconds)
        return switch reason {
        case .microphone: tr("\(from): your microphone was away for \(long).")
        case .system: tr("\(from): the sound of the others was away for \(long).")
        case .sleep: tr("\(from): the Mac slept for \(long).")
        case .crash: tr("Quorum was closed while it recorded. The recording is kept up to \(from).")
        case .disk: tr("The disk was full. The recording is kept up to \(from).")
        case .write: tr("The recording could not be written. It is kept up to \(from).")
        }
    }
}

/// Decides when one side of a recording has to be started again: after its device changed, after it went quiet, and again and again
/// while starting fails. Times are seconds on one clock.
public struct SourceWatch: Sendable {
    /// Since when nothing comes, once that is known to be a fault.
    public private(set) var downSince: Double?
    private var last: Double, started: Double, retry: Double?, failures = 0
    private let begin: Double, alwaysSends: Bool
    /// The first sign of life is still to come: a sound of the microphone, which always sends, or the open device of the call, which may
    /// stay quiet.
    private var owes = true
    private var since: Double? { downSince ?? (owes ? begin : nil) }
    /// A running device calls many times a second.
    static let patience = 3.0
    /// A change of device comes as several messages; the system needs a moment too.
    static let settle = 0.4

    public init(now: Double, alwaysSends: Bool = false) {
        (last, started, begin, self.alwaysSends) = (now, now, now, alwaysSends)
    }

    /// Sound arrived. Returns the gap that ended with it, unless it is too short to notice.
    public mutating func heard(_ now: Double) -> Range<Double>? {
        last = max(last, now)
        guard retry == nil else { return nil }
        let since = self.since
        (downSince, failures, owes) = (nil, 0, false)
        return since.flatMap { now - $0 > 1.5 ? $0..<now : nil }
    }

    /// The device opened, and gets its patience from now on. Returns what a side that may stay quiet missed by opening late.
    public mutating func opened(_ now: Double) -> Range<Double>? {
        started = now
        guard !alwaysSends, owes else { return nil }
        owes = false
        return downSince == nil && now - begin > 1.5 ? begin..<now : nil
    }

    public mutating func changed(_ now: Double) { retry = now + Self.settle }

    /// `expected`: sound must be coming now. A microphone always sends; the call only while something plays.
    public func isDue(_ now: Double, expected: Bool) -> Bool {
        if let retry { return now >= retry }
        return expected && now - max(last, started) > Self.patience
    }

    public mutating func restarted(_ now: Double) {
        downSince = downSince ?? last
        (retry, started) = (nil, now)
    }

    public mutating func failed(_ now: Double) {
        downSince = downSince ?? last
        failures += 1
        retry = now + min(pow(2, Double(failures - 1)), 5)
    }

    /// Since when this side is missing, once that is long enough to tell the user.
    public func lostSince(_ now: Double) -> Double? { since.flatMap { now - $0 > Self.patience ? $0 : nil } }
    public func isLost(_ now: Double) -> Bool { lostSince(now) != nil }
}

/// How much longer the disk lasts for a recording of both sides.
public enum DiskRoom: Equatable, Sendable {
    case fine, low(minutes: Int), full

    /// Kept free, so that the meeting can still be saved and the Mac goes on working.
    static let reserve: Int64 = 200_000_000
    static let perMinute = Int64(sampleRate * 2 * 2 * 60)

    public init(free: Int64) {
        let minutes = Int((free - Self.reserve) / Self.perMinute)
        self = free <= Self.reserve ? .full : minutes < 60 ? .low(minutes: minutes) : .fine
    }
}
