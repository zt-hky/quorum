import Foundation

/// What one voice in one meeting sounds like: a unit vector that is close to the ones of the same person elsewhere.
public struct VoiceSample: Codable, Hashable, Sendable {
    public var meeting: String
    public var speaker: String
    public var seconds: Double
    public var vector: [Float]
    /// The least likeness of a ten second piece to the whole. Low when several people were taken for one; nil in older samples.
    public var agreement: Float?
    /// Likeness of the two halves this speech falls into when it is divided by sound. Nil in samples of older versions, which did not look.
    public var halves: Float?
    /// Taken in by the app because it was sure, not named by the user.
    public var learned: Bool?

    public init(meeting: String, speaker: String, seconds: Double, vector: [Float], agreement: Float? = nil, halves: Float? = nil) {
        self.meeting = meeting
        self.speaker = speaker
        self.seconds = seconds
        self.vector = vector
        self.agreement = agreement
        self.halves = halves
    }

    /// False when this is probably several people taken for one, who then are only asked about.
    public var isOneVoice: Bool { (agreement ?? 1) >= Voiceprint.oneVoice && (halves ?? 1) >= Voiceprint.twoVoices }

    /// Whether the voice may be remembered. Stricter, because a mix that is remembered gives this name to any of them later. A sample nobody
    /// searched for a second person is not good enough.
    public var isWorthKeeping: Bool { isOneVoice && (halves ?? 0) >= Voiceprint.oneVoice }
}

/// Somebody whose voice the user asked to remember, or the user.
public struct Person: Codable, Hashable, Identifiable, Sendable {
    public var id = UUID().uuidString
    public var name: String
    public var samples: [VoiceSample] = []
    /// The owner of this Mac, learned from the microphone in calls.
    public var isMe = false

    public init(name: String, samples: [VoiceSample] = [], isMe: Bool = false) {
        self.name = name
        self.samples = samples
        self.isMe = isMe
    }

    private enum CodingKeys: CodingKey { case id, name, samples, isMe }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        samples = try c.decode([VoiceSample].self, forKey: .samples)
        isMe = try c.decodeIfPresent(Bool.self, forKey: .isMe) ?? false
    }

    public var seconds: Double { samples.reduce(0) { $0 + $1.seconds } }

    public func knows(_ sample: VoiceSample) -> Bool { samples.contains { $0.meeting == sample.meeting && $0.speaker == sample.speaker } }

    /// False when the two sound nothing alike.
    public func couldBe(_ other: Person) -> Bool { Voiceprint.likeness(center, other.center) >= Voiceprint.namesake }

    /// Who it is without how they sound, for places that only show the name.
    public var withoutVoice: Person {
        var copy = self
        copy.samples = []
        return copy
    }

    /// The middle of all samples. A minute of one meeting must not outweigh the others, so long samples count up to 30 s.
    /// Measured against the closest sample and against one middle per microphone: neither is better at the same number of mistakes.
    var center: [Float] {
        guard var sum = samples.first.map({ [Float](repeating: 0, count: $0.vector.count) }) else { return [] }
        for s in samples where s.vector.count == sum.count {
            let weight = Float(min(s.seconds, 30))
            for i in sum.indices { sum[i] += s.vector[i] * weight }
        }
        return Voiceprint.unit(sum)
    }

    static let most = 12

    /// Lets go of what says least: of the samples the app took by itself, else of all, the one most like another. So a voice keeps the
    /// sound of its headset and of its laptop, however many meetings there are with either.
    mutating func trim() {
        while samples.count > Self.most {
            let own = samples.indices.filter { samples[$0].learned == true }
            func closest(_ i: Int) -> Float { samples.indices.filter { $0 != i }.map { Voiceprint.likeness(samples[i].vector, samples[$0].vector) }.max() ?? 0 }
            samples.remove(at: (own.isEmpty ? Array(samples.indices) : own).max { closest($0) < closest($1) }!)
        }
    }
}

/// Measured on 90 Vietnamese speakers (Vietnam-Celeb) with this app's model, 15 of them remembered and 25 strangers at a time, also with
/// a simulated far microphone, and on 420 pairs of people in one recording (AMI, VoxConverse).
public enum Voiceprint {
    public static func unit(_ v: [Float]) -> [Float] {
        let length = v.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return length > 0 ? v.map { $0 / length } : v
    }

    public static func likeness(_ a: [Float], _ b: [Float]) -> Float {
        a.count == b.count ? zip(a, b).reduce(0) { $0 + $1.0 * $1.1 } : 0
    }

    /// Where only one person speaks, long enough to hear the voice.
    public static func alone(_ spans: [SpeakerSpan], besides others: [SpeakerSpan] = []) -> [Int: [SpeakerSpan]] {
        var out: [Int: [SpeakerSpan]] = [:]
        for s in spans {
            var free = [(s.t0, s.t1)]
            for o in spans.filter({ $0.speaker != s.speaker }) + others where o.t0 < s.t1 && o.t1 > s.t0 {
                free = free.flatMap { [($0.0, min($0.1, o.t0)), (max($0.0, o.t1), $0.1)] }.filter { $0.0 < $0.1 }
            }
            out[s.speaker, default: []] += free.filter { $0.1 - $0.0 >= 0.8 }.map { SpeakerSpan(speaker: s.speaker, t0: $0.0, t1: $0.1) }
        }
        return out
    }

    /// What to listen to one by one, to find a second person in what was taken for one voice. When people take short turns, every ten
    /// seconds joined from them hold the same mix and agree with each other, so no piece reaches over the end of a stretch.
    public static func pieces(of spans: [SpeakerSpan]) -> [SpeakerSpan] {
        spans.flatMap { s -> [SpeakerSpan] in
            let count = max(Int(((s.t1 - s.t0) / 5).rounded(.up)), 1), length = (s.t1 - s.t0) / Double(count)
            return length < 2 ? [] : (0..<count).map { SpeakerSpan(speaker: s.speaker, t0: s.t0 + Double($0) * length, t1: s.t0 + Double($0 + 1) * length) }
        }
    }

    /// Divides pieces of speech into the two groups that sound least like each other, and says how alike those are. 1 when there is nothing
    /// to compare.
    public static func halves(_ pieces: [[Float]]) -> Float {
        var ends = (0, 0), least = Float(1)
        for i in pieces.indices { for j in pieces.indices.dropFirst(i + 1) where likeness(pieces[i], pieces[j]) < least { (ends, least) = ((i, j), likeness(pieces[i], pieces[j])) } }
        guard ends.0 != ends.1 else { return 1 }
        var a = pieces[ends.0], b = pieces[ends.1]
        for _ in 0..<8 {
            let isA = pieces.map { likeness($0, a) >= likeness($0, b) }
            func middle(_ side: Bool) -> [Float]? {
                let group = zip(pieces, isA).filter { $1 == side }.map(\.0)
                return group.first.map { first in unit(group.dropFirst().reduce(first) { zip($0, $1).map(+) }) }
            }
            guard let newA = middle(true), let newB = middle(false), (newA, newB) != (a, b) else { break }
            (a, b) = (newA, newB)
        }
        return likeness(a, b)
    }

    /// Shorter speech does not tell a voice reliably.
    public static let minimum = 5.0
    /// From here on a voice gets its name. 20 seconds of a voice remembered from one meeting are named right 85 times in 100, from four
    /// meetings 97 times, and a stranger is named once in 100.
    public static let threshold: Float = 0.65
    /// From here on it is worth a question, which is right 58 times in 100.
    static let doubt: Float = 0.55
    /// From here on the app takes the sample in by itself: in 20 simulated runs over five more meetings each it never took a wrong one, and
    /// voices named right rose from 69 to 83 in 100.
    static let certain: Float = 0.7
    /// Two people this close to one voice are too alike to choose between.
    static let margin: Float = 0.05
    /// Two voices of one recording this alike are one person. Two people never came above 0.54, two halves of one voice are above in 96
    /// of 100.
    static let same: Float = 0.7
    /// Ten second pieces of one voice agree with the whole at least this much, those of a mix of two people mostly do not.
    static let oneVoice: Float = 0.65
    /// The two halves of a voice are less alike than this only when they are two people. In 72 test meetings, most of them noisy, it finds 23
    /// of 33 mixes, of which the pieces of ten seconds found none, and doubts 15 of 189 single voices. At `oneVoice`, which decides what may
    /// be remembered, it is 30 mixes and 36 single voices, one of these in 48 without noise.
    static let twoVoices: Float = 0.55
    /// One person sounds this different once in 100, on another microphone. Two people of one name mostly do.
    static let namesake: Float = 0.2
    /// The voice of the user is learned from this much.
    static let own = 20.0
}

extension [Person] {
    public struct Match: Sendable {
        public var person: Person
        public var likeness: Float
        /// Several people taken for one are only asked about.
        var isOneVoice: Bool
        public var isSure: Bool { isOneVoice && likeness >= Voiceprint.threshold }
        var isCertain: Bool { isOneVoice && likeness >= Voiceprint.certain }
    }

    /// Who the voices of a meeting may belong to: the sure ones to be named, the rest to be asked about. Nobody is given two voices.
    public func match(_ voices: [VoiceSample]) -> [String: Match] {
        let centers = map { ($0, $0.center) }
        var pairs: [(speaker: String, match: Match)] = []
        for v in voices where v.seconds >= Voiceprint.minimum {
            let scores = centers.map { Match(person: $0.0, likeness: Voiceprint.likeness(v.vector, $0.1), isOneVoice: v.isOneVoice) }.sorted { $0.likeness > $1.likeness }
            guard let best = scores.first, best.likeness >= Voiceprint.doubt else { continue }
            if scores.count > 1, best.likeness - scores[1].likeness < Voiceprint.margin { continue }
            pairs.append((v.speaker, best))
        }
        var out: [String: Match] = [:]
        for p in pairs.sorted(by: { $0.match.likeness > $1.match.likeness }) where !out.values.contains(where: { $0.person.id == p.match.person.id }) {
            out[p.speaker] = p.match
        }
        return out
    }

    /// The voices of a meeting that belong to people remembered before.
    public func recognise(_ voices: [VoiceSample]) -> [String: Person] { match(voices).filter(\.value.isSure).mapValues(\.person) }

    /// Files a voice under a name. The same voice was somebody else's before when the user corrects a name.
    public mutating func learn(_ sample: VoiceSample, name: String) {
        forget(meeting: sample.meeting, speaker: sample.speaker)
        let namesakes = indices.filter { self[$0].name.compare(name, options: [.caseInsensitive]) == .orderedSame }
        let likeness = namesakes.map { ($0, Voiceprint.likeness(self[$0].center, sample.vector)) }.max { $0.1 < $1.1 }
        if let (i, how) = likeness, how >= Voiceprint.namesake {
            self[i].samples.append(sample)
            self[i].trim()
        } else {
            // Also a second person of the same name, who sounds nothing like the first.
            append(Person(name: name, samples: [sample]))
        }
        sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Takes in the voices the app is certain of, so that people are known better with every meeting and on every microphone. What the
    /// meeting says counts more than the likeness: `names` are those of its speakers, `refused` the people said not to be in it.
    public mutating func learnByItself(_ voices: [VoiceSample], names: [String: String] = [:], refused: Set<Person.ID> = []) {
        for (speaker, match) in match(voices) where match.isCertain && !refused.contains(match.person.id) && !knows(meeting: voices[0].meeting, speaker: speaker) {
            let name = names[speaker] ?? ""
            guard name.isEmpty || name.compare(match.person.name, options: .caseInsensitive) == .orderedSame,
                  var sample = voices.first(where: { $0.speaker == speaker }), sample.isWorthKeeping,
                  let i = firstIndex(where: { $0.id == match.person.id }) else { continue }
            sample.learned = true
            self[i].samples.append(sample)
            self[i].trim()
        }
    }

    /// The voice on the microphone of a call is the user's. Somebody else at this Mac is not taken for them.
    public mutating func learnOwn(_ voice: VoiceSample, name: String) {
        guard voice.seconds >= Voiceprint.own, voice.isWorthKeeping, !knows(meeting: voice.meeting, speaker: voice.speaker) else { return }
        var sample = voice
        sample.learned = true
        if let i = firstIndex(where: \.isMe) {
            guard Voiceprint.likeness(self[i].center, voice.vector) >= Voiceprint.doubt else { return }
            self[i].samples.append(sample)
            self[i].trim()
        } else if match([voice]).isEmpty {
            append(Person(name: name, samples: [sample], isMe: true))
            sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    public mutating func forget(meeting: String, speaker: String) {
        for i in indices { self[i].samples.removeAll { $0.meeting == meeting && $0.speaker == speaker } }
        removeAll { $0.samples.isEmpty }
    }

    public func knows(meeting: String, speaker: String) -> Bool {
        contains { $0.samples.contains { $0.meeting == meeting && $0.speaker == speaker } }
    }

    /// Two entries that are one person.
    public mutating func merge(_ other: Person.ID, into person: Person.ID) {
        guard other != person, let gone = first(where: { $0.id == other }), let i = firstIndex(where: { $0.id == person }) else { return }
        self[i].samples += gone.samples
        self[i].isMe = self[i].isMe || gone.isMe
        self[i].trim()
        removeAll { $0.id == other }
    }
}

extension [VoiceSample] {
    /// Voices the diarizer told apart although they are one person, each with the one that says more.
    public func split() -> [String: String] {
        var out: [String: String] = [:]
        let ranked = filter(\.isOneVoice).sorted { ($0.seconds, $1.speaker) > ($1.seconds, $0.speaker) }
        for (i, v) in ranked.enumerated() {
            if let same = ranked[..<i].first(where: { out[$0.speaker] == nil && Voiceprint.likeness($0.vector, v.vector) >= Voiceprint.same }) { out[v.speaker] = same.speaker }
        }
        return out
    }

    public mutating func merge(_ speaker: String, into other: String) {
        guard speaker != other, let i = firstIndex(where: { $0.speaker == speaker }) else { return }
        var gone = remove(at: i)
        guard let k = firstIndex(where: { $0.speaker == other }) else {
            gone.speaker = other
            return append(gone)
        }
        let a = Float(self[k].seconds), b = Float(gone.seconds)
        self[k].vector = Voiceprint.unit(zip(self[k].vector, gone.vector).map { $0 * a + $1 * b })
        self[k].seconds += gone.seconds
        self[k].agreement = [self[k].agreement, gone.agreement].compactMap { $0 }.min()
        self[k].halves = [self[k].halves, gone.halves].compactMap { $0 }.min()
    }
}
