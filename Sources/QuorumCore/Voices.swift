import Foundation

/// Somebody the meeting service showed as speaking, by name. Seconds from the start of the recording.
public struct NamedSpan: Codable, Hashable, Sendable {
    public var name: String
    public var t0: Double
    public var t1: Double
    public init(_ name: String, _ t0: Double, _ t1: Double) {
        self.name = name
        self.t0 = t0
        self.t1 = t1
    }
}

/// One message of the browser extension. Everything after `names` came with 1.2; 1.1 sends none of it.
public struct MeetEvent: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case call, speaking, end }
    public var kind: Kind
    /// Unix time.
    public var at: Double
    public var room: String?
    public var title: String?
    /// The name of the user in the call.
    public var me: String?
    public var people: [String]?
    public var names: [String]?
    /// "Microsoft Teams", "Zoom"…; 1.1 knew only Google Meet.
    public var service: String?
    /// People who go by another name since the last message, old to new.
    public var renamed: [String: String]?
    /// The connection ended without the page saying that the call did: the tab closed, or the extension reloads.
    public var lost: Bool?
    /// The version of the extension.
    public var version: String?
    /// How often each signal fired and how much of the page was found. Numbers only.
    public var health: [String: Int]?

    public init(kind: Kind, at: Double, room: String? = nil, lost: Bool? = nil) {
        self.kind = kind
        self.at = at
        self.room = room
        self.lost = lost
    }
}

/// What the extension can and cannot see of the last call, for Settings and for a report about a changed page.
public struct CallHealth: Equatable, Sendable {
    public enum Problem: Equatable, Sendable { case oldExtension, noPeople, noNames, noSelf, noVoices }
    public var service: String
    /// Nil from an extension older than 1.2.
    public var version: String?
    public var counts: [String: Int]
    public var people: Int

    public init(service: String, version: String?, counts: [String: Int], people: Int) {
        self.service = service
        self.version = version
        self.counts = counts
        self.people = people
    }

    /// The one thing most in the way of names. `knowsMe` when the app remembers the user's name from an earlier call.
    public func problem(knowsMe: Bool) -> Problem? {
        func count(_ key: String) -> Int { counts[key] ?? 0 }
        if version == nil { return .oldExtension }
        if people == 0 { return count("tiles") + count("roster") == 0 ? .noPeople : .noNames }
        if count("self") == 0, !knowsMe { return .noSelf }
        // A minute of a call with others in which no signal ever fired.
        if people > 1, count("seconds") >= 60, ["meter", "mark", "list", "captioned", "sound"].allSatisfy({ count($0) == 0 }) { return .noVoices }
        return nil
    }

    /// Holds no name, title or room, so that it can be sent to whoever fixes the extension.
    public func diagnosis(app: String, browser: String, knowsMe: Bool) -> String {
        let lines = ["Quorum \(app), extension \(version ?? "1.1 or older")", "\(service) in \(browser)",
                     "people=\(people) rememberedName=\(knowsMe ? 1 : 0) problem=\(problem(knowsMe: knowsMe).map { "\($0)" } ?? "none")"]
        return (lines + counts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }).joined(separator: "\n")
    }
}

/// Collects who spoke when while a recording runs.
public struct VoiceLog: Codable, Hashable, Sendable {
    /// The user's own name in the call.
    public var me: String?
    public var spans: [NamedSpan] = []
    /// Everybody seen in the call, without the user.
    public var people: Set<String> = []
    private var open: [String: Double] = [:]
    private enum CodingKeys: CodingKey { case me, spans, people }

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        me = try c.decodeIfPresent(String.self, forKey: .me)
        spans = try c.decode([NamedSpan].self, forKey: .spans)
        people = try c.decodeIfPresent(Set<String>.self, forKey: .people) ?? []
    }

    public mutating func present(_ names: [String], me: String?) {
        self.me = me ?? self.me
        people.formUnion(names)
        if let me = self.me { people.remove(me) }
    }

    /// Somebody changed their name during the call; what they said before is theirs too.
    public mutating func rename(_ old: String, to new: String) {
        if me == old { me = new }
        if people.remove(old) != nil { people.insert(new) }
        if let from = open.removeValue(forKey: old) { open[new] = from }
        for i in spans.indices where spans[i].name == old { spans[i].name = new }
    }

    public mutating func speaking(_ names: [String], at t: Double) {
        for (name, from) in open where !names.contains(name) {
            open[name] = nil
            if t > from { spans.append(NamedSpan(name, from, t)) }
        }
        for name in names where open[name] == nil { open[name] = max(t, 0) }
    }

    /// Everything up to `t` as it would be saved, while the log goes on. Nil when nobody was seen or heard yet.
    public func upTo(_ t: Double) -> VoiceLog? {
        var copy = self
        copy.finish(at: t)
        return copy.spans.isEmpty && copy.people.isEmpty && copy.me == nil ? nil : copy
    }

    /// Who the page showed most between two moments, without the user. With one other person in the call it is always them.
    public func speaker(from t0: Double, to t1: Double) -> String? {
        if me != nil, people.count == 1 { return people.first }
        var shown: [String: Double] = [:]
        for s in spans.reversed().prefix(200) + open.map({ NamedSpan($0.key, $0.value, t1 + Voices.lag) }) where s.name != me {
            let both = min(s.t1 - Voices.lag, t1) - max(s.t0 - Voices.lag, t0)
            if both > 0.2 { shown[s.name, default: 0] += both }
        }
        return shown.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }

    public mutating func finish(at t: Double) {
        speaking([], at: t)
        spans.sort { ($0.t0, $0.name) < ($1.t0, $1.name) }
    }
}

public enum Voices {
    /// New numbers for the speakers of a second run: the ones they had in the transcript of the first, found by who spoke when. The names
    /// the user gave then stay with their voices, also when another model tells them apart. A speaker in `merged` was several on purpose.
    public static func numbers(_ spans: [SpeakerSpan], like old: [Turn], merged: Set<String> = []) -> [Int: Int] {
        var both: [Int: [Int: Double]] = [:], total: [Int: Double] = [:]
        let old = old.compactMap { turn in turn.speaker.hasPrefix("s") ? Int(turn.speaker.dropFirst()).map { ($0, turn.t0, turn.t1) } : nil }
        for s in spans {
            total[s.speaker, default: 0] += s.t1 - s.t0
            for (number, t0, t1) in old where t0 < s.t1 && t1 > s.t0 { both[s.speaker, default: [:]][number, default: 0] += min(t1, s.t1) - max(t0, s.t0) }
        }
        let pairs = both.flatMap { speaker, times in times.map { (speaker, $0.key, $0.value) } }.sorted { ($0.2, $1.0, $1.1) > ($1.2, $0.0, $0.1) }
        var out: [Int: Int] = [:], taken: Set<Int> = []
        // Less than a third of what somebody says is an overlap by chance.
        for (speaker, number, time) in pairs where out[speaker] == nil && time * 3 >= total[speaker]! {
            guard !taken.contains(number) || merged.contains(Speaker.remote(number)) else { continue }
            out[speaker] = number
            taken.insert(number)
        }
        var next = old.map(\.0).max() ?? 0
        for speaker in total.keys.sorted() where out[speaker] == nil {
            next += 1
            out[speaker] = next
        }
        return out
    }

    /// The people at the microphone of a recording whose call nobody noted. What the Mac plays may come back through it, so only who
    /// speaks while the Mac is quiet counts. Empty when that is one person, the user; else their spans, numbered after `theirs`.
    public static func atMicrophone(_ heard: [SpeakerSpan], besides macSpeech: [SpeakerSpan], after theirs: [SpeakerSpan]) -> [SpeakerSpan] {
        let quiet = Voiceprint.alone(heard, besides: macSpeech)
        let people = quiet.filter { $0.value.reduce(0) { $0 + $1.t1 - $1.t0 } >= presence }.keys.sorted()
        guard people.count > 1 else { return [] }
        // Speaker 1 is the Mac's track when nobody was told apart there.
        let last = max(theirs.map(\.speaker).max() ?? 1, 1)
        let numbers = Dictionary(uniqueKeysWithValues: people.enumerated().map { ($1, last + 1 + $0) })
        return heard.compactMap { s in numbers[s.speaker].map { SpeakerSpan(speaker: $0, t0: s.t0, t1: s.t1) } }
    }

    /// Less than this is more likely an echo or a slip of the diarizer than somebody at the microphone.
    static let presence = 3.0

    /// The page shows a voice this much after it is heard.
    static let lag = 0.4
    /// Less than this in the whole call may be a repaint of the page, not a voice.
    static let evidence = 1.0

    /// Gives the voices of the call their names. Voices told apart by sound have exact edges but no names; the page has names
    /// but late, rough edges. So every span keeps its edges and takes the name shown for most of it; one too short to be shown
    /// takes the usual name of its voice. Without spans by sound the page's own are used.
    public static func name(_ heard: [SpeakerSpan], from log: VoiceLog) -> (spans: [SpeakerSpan], names: [String: String]) {
        if log.me != nil, log.people.count == 1, let only = log.people.first { return alone(heard, only) }
        // Without the user's own name, one of two people in a call may well be the user: a wrong name is worse than none.
        if log.me == nil, (1...2).contains(log.people.count) { return (heard, [:]) }
        var total: [String: Double] = [:]
        for s in log.spans { total[s.name, default: 0] += s.t1 - s.t0 }
        let shown = log.spans.filter { $0.name != log.me && total[$0.name]! >= evidence }.map { NamedSpan($0.name, max($0.t0 - lag, 0), max($0.t1 - lag, 0)) }
        guard !shown.isEmpty else { return (heard, [:]) }
        var ids: [String: Int] = [:]
        for s in shown where ids[s.name] == nil { ids[s.name] = ids.count + 1 }
        func finish(_ spans: [SpeakerSpan]) -> ([SpeakerSpan], [String: String]) {
            (spans, Dictionary(uniqueKeysWithValues: ids.map { (Speaker.remote($0.value), $0.key) }))
        }
        guard !heard.isEmpty else { return finish(shown.map { SpeakerSpan(speaker: ids[$0.name]!, t0: $0.t0, t1: $0.t1) }) }

        let overlaps = heard.map { span -> [String: Double] in
            var time: [String: Double] = [:]
            for s in shown {
                let both = min(s.t1, span.t1) - max(s.t0, span.t0)
                if both > 0 { time[s.name, default: 0] += both }
            }
            return time
        }
        func most(_ time: [String: Double]) -> String? { time.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key }
        var usual: [Int: [String: Double]] = [:]
        for (span, time) in zip(heard, overlaps) { usual[span.speaker, default: [:]].merge(time, uniquingKeysWith: +) }
        var out: [SpeakerSpan] = []
        for (span, time) in zip(heard, overlaps) {
            let shownFor = time.values.reduce(0, +)
            let clear = shownFor >= min(0.3 * (span.t1 - span.t0), 1)
            if let name = clear ? most(time) : most(usual[span.speaker] ?? [:]) {
                out.append(SpeakerSpan(speaker: ids[name]!, t0: span.t0, t1: span.t1))
            } else {
                // Never shown at all, such as a phone line: it stays a numbered voice of its own.
                let id = ids["\u{0}\(span.speaker)"] ?? ids.count + 1
                ids["\u{0}\(span.speaker)"] = id
                out.append(SpeakerSpan(speaker: id, t0: span.t0, t1: span.t1))
            }
        }
        ids = ids.filter { !$0.key.hasPrefix("\u{0}") }
        return finish(out)
    }

    /// With one other person in the call the voices are theirs, whatever the page showed. Only a second voice that says a good part
    /// of it is somebody beside them.
    private static func alone(_ heard: [SpeakerSpan], _ name: String) -> ([SpeakerSpan], [String: String]) {
        var time: [Int: Double] = [:]
        for s in heard { time[s.speaker, default: 0] += s.t1 - s.t0 }
        let total = time.values.reduce(0, +)
        let main = time.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
        var ids: [Int: Int] = [:]
        for (speaker, seconds) in time.sorted(by: { $0.key < $1.key }) {
            let isOther = speaker != main && seconds >= 15 && seconds >= total * 0.2
            ids[speaker] = isOther ? (ids.values.max() ?? 1) + 1 : 1
        }
        return (heard.map { SpeakerSpan(speaker: ids[$0.speaker]!, t0: $0.t0, t1: $0.t1) }, [Speaker.remote(1): name])
    }
}
