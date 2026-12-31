import Foundation

/// One stretch of speech in the live transcript.
public struct LiveLine: Identifiable, Hashable, Sendable {
    public let id: Int
    /// `Speaker.me`, or "s1" and so on; everybody on the other side is "s1" until voices are told apart.
    public var speaker: String
    /// Seconds from the start of the recording.
    public var t0: Double
    public var text: String
    /// The rest of `text` after this many characters may still change.
    public var settled: Int
    /// The rest of `text` after this many characters is the phrase said last in the meeting; nothing of the other lines is.
    public var fresh: Int

    public init(id: Int, speaker: String, t0: Double, text: String, settled: Int, fresh: Int = .max) {
        self.id = id
        self.speaker = speaker
        self.t0 = t0
        self.text = text
        self.settled = settled
        self.fresh = fresh
    }
}

/// Finds the phrases in one side of the call while it is recorded, and keeps the sound of the current one. What it holds is bounded: a
/// phrase is cut at `longest`, and silence is let go at once.
public struct LivePhrases: Sendable {
    public struct Phrase: Sendable {
        /// Samples from the start of the recording.
        public var start: Int
        public var audio: [Int16]
        public var end: Int { start + audio.count }
        public var t0: Double { Double(start) / Double(sampleRate) }
        public var t1: Double { Double(end) / Double(sampleRate) }
    }

    /// Samples per value of the voice detector.
    public static let frame = 512
    static let longest = sampleRate * 12
    /// Kept around speech, because the detector hears the first consonant late.
    static let pad = sampleRate / 4
    /// A hole in the sound longer than this is not filled: `jump` over it.
    public static let hole = 1.5
    private static let speech: Float = 0.5, silence: Float = 0.35, shortest = sampleRate / 4

    /// A pause this long ends a phrase; inside a sentence people stop for less.
    private let pause: Int
    private var audio: [Int16] = []
    /// Where `audio` starts in the recording, and how far the detector has listened.
    private var start = 0, heard = 0
    private var values: [Float] = []
    private var from: Int?
    private var lastSpeech = 0, spoken = 0

    public init(pause: Double = 0.6) { self.pause = Int(pause * Double(sampleRate)) }

    /// Seconds between the sound received so far and `time`.
    public func missing(before time: Double) -> Double { time - Double(start + audio.count) / Double(sampleRate) }

    /// Adds sound that begins at `time`. Returns it as the voice detector must hear it: on the clock, with small holes as silence.
    public mutating func add(_ samples: [Int16], at time: Double) -> [Int16] {
        let hole = missing(before: time)
        let new = hole > 0.1 ? [Int16](repeating: 0, count: Int(hole * Double(sampleRate))) + samples : samples
        audio += new
        return new
    }

    /// Goes on at `time` after a long hole; the phrase before it has ended. The detector starts afresh too.
    public mutating func jump(to time: Double) -> [Phrase] {
        let last = current
        audio = []
        from = nil
        start = max(Int(time * Double(sampleRate)), start)
        heard = start
        return last.map { [$0] } ?? []
    }

    /// The sound of the next `count` frames that the detector has values for, before `hear` takes them; each with its place in the recording.
    public func frames(_ count: Int, _ body: (_ i: Int, _ samples: ArraySlice<Int16>, _ frame: Int) -> Void) {
        for i in 0..<count {
            let from = heard - start + i * Self.frame
            body(i, audio[min(from, audio.count)..<min(from + Self.frame, audio.count)], (heard + i * Self.frame) / Self.frame)
        }
    }

    /// Takes what the detector says of the sound added, one value per frame. Returns the phrases that ended.
    public mutating func hear(_ probabilities: [Float]) -> [Phrase] {
        var done: [Phrase] = []
        for p in probabilities {
            let at = heard
            heard += Self.frame
            if p >= Self.speech || (from != nil && p >= Self.silence) {
                if from == nil { (from, spoken, values) = (max(at - Self.pad, start), 0, []) }
                lastSpeech = heard
                spoken += Self.frame
            }
            guard let begin = from else { continue }
            values.append(p)
            if heard - lastSpeech >= pause {
                if spoken >= Self.shortest { done.append(cut(begin, lastSpeech + Self.pad)) }
                from = nil
            } else if heard - begin >= Self.longest {
                // Nobody paused: the least certain moment of the last third is the best place there is.
                let third = values.count * 2 / 3, weakest = (third..<max(values.count - 8, third + 1)).min { values[$0] < values[$1] }!
                let middle = heard - (values.count - weakest) * Self.frame + Self.frame / 2
                done.append(cut(begin, middle))
                // The weakest moment may be a pause that has only begun, with nothing said after it.
                (from, spoken) = lastSpeech > middle ? (middle, lastSpeech - middle) : (nil, 0)
                values.removeFirst(weakest)
            }
        }
        let keep = from ?? max(heard - Self.pad, start)
        audio.removeFirst(min(keep - start, audio.count))
        start = keep
        return done
    }

    /// The phrase being said now, once there is something to hear in it.
    public var current: Phrase? { from.flatMap { spoken >= Self.shortest ? cut($0, lastSpeech + Self.pad) : nil } }

    private func cut(_ a: Int, _ b: Int) -> Phrase { Phrase(start: a, audio: Array(audio[a - start..<min(b - start, audio.count)])) }
}

/// The text of a phrase that is transcribed again and again while it grows. Words two runs in a row agree on are settled and never
/// change; the last word may be half said and always waits.
public struct LiveText: Sendable {
    public private(set) var settled: [String] = []
    public private(set) var open: [String] = []

    public init() {}

    public var words: [String] { settled + open }

    public mutating func take(_ text: String, ended: Bool) {
        let new = rest(text.split(whereSeparator: \.isWhitespace).map(String.init))
        if ended {
            settled += new
            open = []
            return
        }
        let agreed = min(zip(new, open).prefix { Align.key($0) == Align.key($1) }.count, max(new.count - 1, 0))
        settled += new.prefix(agreed)
        open = Array(new.dropFirst(agreed))
    }

    /// The words that follow the settled ones in a new run, which may have heard those differently this time.
    private func rest(_ words: [String]) -> [String] {
        Array(words.dropFirst(Align.length(of: settled.map(Align.key), in: words.map(Align.key))))
    }
}

/// Hears whether the microphone picks up the loudspeakers: its level then follows the level of the call, a little later and at a steady
/// distance. Such moments are taken from the voice detector, so an echo is not even transcribed. Who speaks over it is louder and stays.
public struct EchoGate: Sendable {
    /// Levels in decibels, one per frame of the voice detector; the call by its place in the recording.
    private var theirs: [Int: Float] = [:]
    private var pairs: [(mine: Float, at: Int)] = []
    private var sinceFit = 0
    /// What is known of the echo: frames it comes later, and decibels it is quieter.
    private var path: (delay: Int, loss: Float)?

    /// About 40 s of sound with the others talking, looked at every two seconds.
    private static let window = 1250, step = 60
    private static let longestDelay = 14, silence: Float = -55, margin: Float = 6

    public init() {}

    public var hasEcho: Bool { path != nil }

    static func level(_ samples: ArraySlice<Int16>) -> Float {
        let power = samples.reduce(Float(0)) { $0 + Float($1) * Float($1) } / Float(max(samples.count, 1))
        return 10 * log10(power / (32768 * 32768) + 1e-10)
    }

    /// The sound of the others, frame by frame. `frame` counts from the start of the recording.
    public mutating func others(_ samples: ArraySlice<Int16>, frame: Int) {
        theirs[frame] = Self.level(samples)
        theirs[frame - Self.window - 200] = nil
    }

    /// Whether this frame of the microphone is nothing but the loudspeakers.
    public mutating func isEcho(_ samples: ArraySlice<Int16>, frame: Int) -> Bool {
        let mine = Self.level(samples)
        if level(frame, 0...Self.longestDelay) > Self.silence {
            pairs.append((mine, frame))
            if pairs.count > Self.window { pairs.removeFirst(pairs.count - Self.window) }
            sinceFit += 1
            if sinceFit >= Self.step, pairs.count >= Self.step * 3 {
                sinceFit = 0
                fit()
            }
        }
        guard let path else { return false }
        // The room answers for a while, so the loudest of the last moments counts.
        let source = level(frame, max(path.delay - 1, 0)...path.delay + 6)
        return source > Self.silence && mine < source + path.loss + Self.margin
    }

    private func level(_ frame: Int, _ delays: ClosedRange<Int>) -> Float { delays.reduce(-100) { max($0, theirs[frame - $1] ?? -100) } }

    private mutating func fit() {
        var best: (r: Float, delay: Int) = (0, 0)
        for delay in 0...Self.longestDelay {
            var n: Float = 0, x: Float = 0, y: Float = 0, xx: Float = 0, yy: Float = 0, xy: Float = 0
            for (mine, at) in pairs {
                guard let a = theirs[at - delay], a > Self.silence else { continue }
                (n, x, y, xx, yy, xy) = (n + 1, x + a, y + mine, xx + a * a, yy + mine * mine, xy + a * mine)
            }
            let spread = (n * xx - x * x) * (n * yy - y * y)
            if n >= Float(Self.step), spread > 0, case let r = (n * xy - x * y) / spread.squareRoot(), r > best.r { best = (r, delay) }
        }
        // Two people who talk at the same time do not rise and fall together.
        guard best.r >= 0.6 else { return path = nil }
        let distances = pairs.compactMap { pair in theirs[pair.at - best.delay].flatMap { $0 > Self.silence ? pair.mine - $0 : nil } }.sorted()
        // The middle, because the user speaks over some of it.
        path = (best.delay, distances[distances.count / 2])
    }
}

/// Decides how often to listen: every second, less often when the Mac is busy, not at all on a saved battery or a hot Mac.
public struct LivePace: Sendable {
    public enum Rest: Sendable { case battery, heat, behind }
    public struct Conditions: Sendable {
        public var lowPower: Bool
        /// `ProcessInfo.ThermalState`: 0 nominal, 1 fair, 2 serious, 3 critical.
        public var heat: Int
        public init(lowPower: Bool, heat: Int) {
            self.lowPower = lowPower
            self.heat = heat
        }
    }

    /// Seconds between two runs over the current phrase.
    public private(set) var interval = 1.0
    public private(set) var rest: Rest?
    private var load = 0.0, until = 0.0
    static let slowest = 4.0, backlog = 12.0, pause = 30.0

    public init() {}

    /// Called before each round. `backlog` is the sound nobody has listened to yet, in seconds.
    public mutating func check(_ now: Double, _ c: Conditions, backlog: Double) {
        if c.lowPower { rest = .battery } else if c.heat >= 2 { rest = .heat } else if backlog > Self.backlog {
            (rest, until) = (.behind, now + Self.pause)
        } else if rest != .behind || now >= until {
            if rest != nil { (load, interval) = (0, 1) }
            rest = nil
        }
        // A warm Mac gets half the work.
        if c.heat == 1 { interval = max(interval, 2) }
    }

    /// `work` seconds of computing in a round of `wall` seconds. The share is taken over the last few seconds.
    public mutating func worked(_ work: Double, of wall: Double) {
        load += (1 - exp(-wall / 3)) * (min(work / wall, 1) - load)
        if load > 0.4 { interval = min(interval * pow(1.25, wall), Self.slowest) } else if load < 0.2 { interval = max(interval / pow(1.1, wall), 1) }
    }
}

/// Puts the phrases of both sides into lines: in order, without what the microphone hears from the speakers, and with phrases of one
/// person that follow each other in one line.
public struct LiveBoard: Sendable {
    private struct Entry: Sendable {
        var id: Int, mine: Bool, speaker: String, t0: Double, t1: Double, text = LiveText(), ended = false
        /// For the microphone: the words that are the user's own.
        var own: [String]?
        var words: [String] { own ?? text.words }
        /// With an echo cut out, nothing is certain before the phrase ends.
        var firm: Int { ended ? words.count : own == nil || own == text.words ? text.settled.count : 0 }
    }

    /// Lines nothing will change any more, and the phrases of the last minute.
    private var past: [LiveLine] = []
    private var entries: [Entry] = []
    private var count = 0
    private static let memory = 60.0
    /// Hours of meeting stay far below this.
    private static let most = 5000

    public init() {}

    public var lines: [LiveLine] {
        let newest = entries.filter { !$0.words.isEmpty }.max { $0.t1 < $1.t1 }?.id
        return past + groups().map { line($0, newest: newest) }
    }

    /// Text of a phrase of one side: again and again while it grows, then once with `ended`.
    public mutating func put(_ text: String, mine: Bool, speaker: String, t0: Double, t1: Double, ended: Bool) {
        let i: Int
        if let open = entries.lastIndex(where: { $0.mine == mine && !$0.ended }) { i = open } else {
            count += 1
            i = entries.firstIndex { $0.t0 > t0 } ?? entries.count
            entries.insert(Entry(id: count, mine: mine, speaker: speaker, t0: t0, t1: t1), at: i)
        }
        entries[i].speaker = speaker
        entries[i].t1 = t1
        entries[i].text.take(text, ended: ended)
        entries[i].ended = ended
        dropEcho()
        retire(before: t1 - Self.memory)
    }

    /// Ends phrases that will not be heard to their end, such as before a pause.
    public mutating func close() {
        for i in entries.indices where !entries[i].ended {
            entries[i].text.take(entries[i].text.words.joined(separator: " "), ended: true)
            entries[i].ended = true
        }
        dropEcho()
    }

    /// All phrases of the last minute are judged together, because one short "ok" alone does not prove an echo. The verdict on older ones
    /// stands: what they repeat is about to be let go, and without it an echo looks like the user's own words.
    private mutating func dropEcho() {
        func words(_ e: Entry) -> [SpokenWord] { Turns.words(of: e.text.words.joined(separator: " "), t0: e.t0, t1: e.t1) }
        let theirs = entries.filter { !$0.mine }.flatMap(words)
        let mine = entries.indices.filter { entries[$0].mine && !entries[$0].text.words.isEmpty }
        guard !mine.isEmpty, !theirs.isEmpty else { return }
        let (own, hasEcho) = Turns.ownWords(mine.map { Turn(speaker: Speaker.me, words: words(entries[$0])) }, of: theirs)
        let newest = entries.map(\.t1).max()!
        for (i, own) in zip(mine, own) where entries[i].own == nil || entries[i].t1 > newest - Self.memory / 2 {
            let e = entries[i]
            // The first words of a phrase cannot be told from an echo yet, so they wait while the other side talks.
            let waits = hasEcho && !e.ended && e.text.words.count < 5 && entries.contains { !$0.mine && $0.t0 < e.t1 && $0.t1 > e.t0 }
            entries[i].own = waits ? [] : own
        }
    }

    /// Phrases that make one line.
    private func groups() -> [[Entry]] {
        var out: [[Entry]] = []
        for e in entries where !e.words.isEmpty {
            if let last = out.last?.last, last.speaker == e.speaker, last.ended, e.t0 - last.t1 < 2.5,
               out[out.count - 1].reduce(0, { $0 + $1.words.count }) < 40 {
                out[out.count - 1].append(e)
            } else {
                out.append([e])
            }
        }
        return out
    }

    private func line(_ group: [Entry], newest: Int?) -> LiveLine {
        let last = group[group.count - 1], before = group.dropLast().flatMap(\.words), old = before.joined(separator: " ").count
        return LiveLine(id: group[0].id, speaker: last.speaker, t0: group[0].t0, text: (before + last.words).joined(separator: " "),
                        settled: (before + last.words.prefix(last.firm)).joined(separator: " ").count,
                        fresh: last.id == newest ? old + (old > 0 ? 1 : 0) : .max)
    }

    private mutating func retire(before t: Double) {
        let old = groups().prefix { $0.allSatisfy { $0.ended && $0.t1 < t } }
        guard let last = old.last?.last else { return }
        past = (past + old.map { line($0, newest: nil) }).suffix(Self.most)
        entries.removeSubrange(...entries.firstIndex { $0.id == last.id }!)
    }
}
