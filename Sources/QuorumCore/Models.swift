import Foundation

public struct SpokenWord: Codable, Hashable, Sendable {
    public var text: String
    public var t0: Double
    public var t1: Double
    public init(_ text: String, _ t0: Double, _ t1: Double) {
        self.text = text
        self.t0 = t0
        self.t1 = t1
    }
}

public struct SpeakerSpan: Codable, Hashable, Sendable {
    public var speaker: Int
    public var t0: Double
    public var t1: Double
    public init(speaker: Int, t0: Double, t1: Double) {
        self.speaker = speaker
        self.t0 = t0
        self.t1 = t1
    }
}

/// One uninterrupted stretch of speech. `starts` has one time per whitespace-separated word of `text`.
public struct Turn: Codable, Hashable, Identifiable, Sendable {
    public var id: Int
    public var speaker: String
    public var t0: Double
    public var t1: Double
    public var text: String
    public var starts: [Double]

    public init(id: Int = 0, speaker: String, words: [SpokenWord]) {
        // Some services time "New York" as one word.
        let words = words.flatMap { $0.text.contains(where: \.isWhitespace) ? Turns.words(of: $0.text, t0: $0.t0, t1: $0.t1) : [$0] }
        self.id = id
        self.speaker = speaker
        t0 = words.first?.t0 ?? 0
        t1 = words.last?.t1 ?? 0
        text = words.map(\.text).joined(separator: " ")
        starts = words.map(\.t0)
    }

    public init(from decoder: any Decoder) throws {
        let all = try decoder.container(keyedBy: CodingKeys.self)
        (id, speaker) = (try all.decode(Int.self, forKey: .id), try all.decode(String.self, forKey: .speaker))
        (t0, t1) = (try all.decode(Double.self, forKey: .t0), try all.decode(Double.self, forKey: .t1))
        (text, starts) = (try all.decode(String.self, forKey: .text), try all.decode([Double].self, forKey: .starts))
        // A file may come from an older version, which counted them otherwise.
        setText(text)
    }

    public var words: [Substring] { text.split(whereSeparator: \.isWhitespace) }

    public mutating func setText(_ new: String) {
        text = new
        let n = words.count
        if n != starts.count {
            starts = (0..<n).map { t0 + (t1 - t0) * Double($0) / Double(max(n, 1)) }
        }
    }
}

public enum Speaker {
    /// The microphone track of a call: the person who owns this Mac.
    public static let me = "me"
    public static func remote(_ n: Int) -> String { "s\(n)" }
}

public struct Transcript: Codable, Hashable, Identifiable, Sendable {
    public var engineID: String
    public var engineName: String
    public var createdAt: Date
    /// Wall time the engine needed.
    public var seconds: Double
    public var turns: [Turn]
    public var edited = false
    /// Set on an edited one that a new run replaced.
    public internal(set) var version: Int?

    public init(engineID: String, engineName: String, createdAt: Date = .now, seconds: Double, turns: [Turn]) {
        self.engineID = engineID
        self.engineName = engineName
        self.createdAt = createdAt
        self.seconds = seconds
        self.turns = turns
    }

    public var wordCount: Int { turns.reduce(0) { $0 + $1.words.count } }
}

public struct Minutes: Codable, Hashable, Sendable {
    public struct Point: Codable, Hashable, Sendable {
        public var text: String
        public var t: Double?
        public init(_ text: String, t: Double? = nil) {
            self.text = text
            self.t = t
        }
    }
    public struct Topic: Codable, Hashable, Sendable {
        public var title: String
        public var points: [Point]
        /// Things compared or figures listed, as rows of cells with the header first; nil for most subjects.
        public var table: [[String]]?
        public init(title: String, points: [Point], table: [[String]]? = nil) {
            self.title = title
            self.points = points
            self.table = table
        }
    }
    public struct Action: Codable, Hashable, Sendable {
        public var task: String
        public var owner: String?
        public var due: String?
        /// `due` as YYYY-MM-DD, when the writer could work it out.
        public var dueDate: String?
        public var t: Double?
        public var done = false
        public init(task: String, owner: String? = nil, due: String? = nil, dueDate: String? = nil, t: Double? = nil) {
            self.task = task
            self.owner = owner
            self.due = due
            self.dueDate = dueDate
            self.t = t
        }
    }

    public var title: String
    public var summary: String
    public var topics: [Topic]
    public var decisions: [Point]
    public var actions: [Action]
    public var questions: [Point]
    /// Nil in minutes from before there were kinds.
    public var kind: MinutesKind?
    /// The name of the user's prompt they were written after.
    public var prompt: String?
    /// The document as the user left it; nil while nobody has edited what the writer returned. Set it through `body`.
    public var blocks: [Block]?

    public init(title: String, summary: String, topics: [Topic] = [], decisions: [Point] = [], actions: [Action] = [],
                questions: [Point] = [], kind: MinutesKind? = nil) {
        self.title = title
        self.summary = summary
        self.topics = topics
        self.decisions = decisions
        self.actions = actions
        self.questions = questions
        self.kind = kind
    }
}

public struct MinutesRun: Codable, Hashable, Identifiable, Sendable {
    public var providerID: String
    public var name: String
    public var transcriptID: String
    public var createdAt: Date
    public var seconds: Double
    public var inputTokens: Int?
    public var outputTokens: Int?
    public var minutes: Minutes
    /// Names and jargon the writer found in the transcript.
    public var terms: [Keyword]?
    /// Nil in minutes of version 0.2, which did not say: they count as edited.
    public var edited: Bool? = false
    /// Set on an edited one that a new run replaced.
    public internal(set) var version: Int?

    public init(providerID: String, name: String, transcriptID: String, createdAt: Date = .now, seconds: Double,
                inputTokens: Int?, outputTokens: Int?, minutes: Minutes) {
        self.providerID = providerID
        self.name = name
        self.transcriptID = transcriptID
        self.createdAt = createdAt
        self.seconds = seconds
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.minutes = minutes
    }
}

public struct Meeting: Codable, Hashable, Identifiable, Sendable {
    public enum State: String, Codable, Sendable { case recording, recorded, processed }

    public struct Sent: Codable, Hashable, Sendable {
        /// ID of the output.
        public var destination: String
        public var at: Date
        public var link: String?
        /// What the service calls the document, so that sending again updates it: page ID, note ID or file path.
        public var externalID: String?
        /// Other documents made along with it: reminder IDs, the transcript's own page.
        public var items: [String]?
        /// State of the document as it was left; a note the user edited since is not overwritten.
        public var revision: String?
        /// Only the transcript went, because there were no minutes yet.
        public var withoutMinutes: Bool?
        public init(destination: String, at: Date = .now, link: String? = nil, externalID: String? = nil, items: [String]? = nil,
                    revision: String? = nil, withoutMinutes: Bool? = nil) {
            self.destination = destination
            self.at = at
            self.link = link
            self.externalID = externalID
            self.items = items
            self.revision = revision
            self.withoutMinutes = withoutMinutes
        }
    }

    public var id: String
    public var title: String
    /// False while the title is the automatic one; the minutes may then replace it.
    public var titleEdited = false
    public var startedAt: Date
    public var duration: Double = 0
    public var app: String?
    public var state: State = .recording
    public var notes = ""
    public var speakerNames: [String: String] = [:]
    /// Speakers the app named by their voice; the user may still correct them.
    public var recognised: Set<String> = []
    /// Speakers who may be somebody the app knows, but only the user can say; these people come without their voices.
    public var suggested: [String: Person] = [:]
    /// People the user said are not in this meeting when asked.
    public var refused: Set<Person.ID> = []
    /// Speakers the user made of several.
    public var merged: Set<String> = []
    /// The transcript and minutes the user settled on; they feed the next step and the outputs.
    public var transcriptID: String?
    public var minutesID: String?
    /// True once the user picked it in a comparison, as opposed to the automatic first one.
    public var transcriptPicked = false
    public var minutesPicked = false
    /// What went wrong in the last run, one line per engine or output.
    public var problems: [String] = []
    public var sent: [Sent] = []
    /// The steps before the minutes that outputs were told of, as `Output.mark` writes them.
    public var told: Set<String> = []
    /// The user stopped the last run.
    public var stopped = false
    /// The kind of minutes the user asked for; nil leaves it to the settings, and those to the writer.
    public var kind: MinutesKind?
    /// True when the user left the kind of this meeting's minutes to the writer, whatever the settings say; counts while `kind` is nil.
    public var writerChooses: Bool?
    /// A copy of the user's prompt for `MinutesKind.own`, which survives its deletion and reaches other devices, where the settings do not.
    public var prompt: MinutesPrompt?
    /// What the user asks of this one meeting's minutes.
    public var request: String?
    /// Where the recording misses something.
    public var gaps: [Gap] = []
    /// Whether a call was on while it was recorded; nil when nobody watched: an imported file, or a recording of an older version.
    public var hadCall: Bool?
    /// The speakers heard on the microphone track; empty in meetings of older versions.
    public var onMic: Set<String> = []
    /// The meeting this recording is to be added to; set until the two are joined.
    public var continues: String?

    private enum CodingKeys: CodingKey {
        case id, title, titleEdited, startedAt, duration, app, state, notes, speakerNames, recognised, transcriptID, minutesID, transcriptPicked,
             minutesPicked, problems, sent, stopped, kind, gaps, suggested, refused, merged, hadCall, onMic, told, continues, writerChooses, prompt, request
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        startedAt = try c.decode(Date.self, forKey: .startedAt)
        // The rest came later, may be missing in a hand-written file, or comes from a newer version in a form unknown here. Nothing of
        // it is worth losing the meeting for.
        func value<T: Decodable>(_ key: CodingKeys, _ usual: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? usual }
        app = value(.app, nil)
        state = value(.state, .recorded)
        titleEdited = value(.titleEdited, false)
        duration = value(.duration, 0)
        notes = value(.notes, "")
        speakerNames = value(.speakerNames, [:])
        recognised = value(.recognised, [])
        transcriptID = value(.transcriptID, nil)
        minutesID = value(.minutesID, nil)
        transcriptPicked = value(.transcriptPicked, false)
        minutesPicked = value(.minutesPicked, false)
        problems = value(.problems, [])
        sent = value(.sent, [Lossy<Sent>]()).compactMap(\.value)
        stopped = value(.stopped, false)
        kind = value(.kind, nil)
        writerChooses = value(.writerChooses, nil)
        prompt = value(.prompt, nil)
        request = value(.request, nil)
        gaps = value(.gaps, [Lossy<Gap>]()).compactMap(\.value)
        suggested = value(.suggested, [:])
        refused = value(.refused, [])
        merged = value(.merged, [])
        hadCall = value(.hadCall, nil)
        onMic = value(.onMic, [])
        told = value(.told, [])
        continues = value(.continues, nil)
    }

    public init(id: String, title: String, startedAt: Date, app: String?) {
        self.id = id
        self.title = title
        self.startedAt = startedAt
        self.app = app
    }

    /// Whose voices are told apart: those at the microphone (`room`), those on the Mac's track beside the user (`call`), or both, each
    /// on its own, when no call was noted and yet the Mac played: a call Quorum does not know, or a video in a room.
    public enum Listening: Sendable { case room, call, both }

    public func listening(callTrackIsSilent: Bool) -> Listening { callTrackIsSilent ? .room : hadCall == true ? .call : .both }

    /// Takes over what recovering a cut recording found out, and nothing else: the rest may have changed meanwhile.
    public mutating func take(recovered: Meeting) {
        (duration, state, gaps) = (recovered.duration, recovered.state, recovered.gaps)
    }

    /// The names the app gave to speakers it recognised as `name` stay as if the user had written them.
    public mutating func keepName(_ name: String) {
        recognised = recognised.filter { speakerNames[$0] != name }
    }

    /// Two people turned out to be one, or somebody got another name: whoever was called `old` here is `person` now.
    public mutating func rename(speakersNamed old: String, to person: Person) {
        for (speaker, name) in speakerNames where name == old { speakerNames[speaker] = person.name }
        for (speaker, guess) in suggested where guess.name == old { suggested[speaker] = person.withoutVoice }
    }

    /// The people heard, or named by the user.
    public func attendees(_ transcript: Transcript?) -> [String] {
        let speakers = transcript.map { Set($0.turns.map(\.speaker)) } ?? Set(speakerNames.keys)
        return speakers.sorted().map { name(of: $0) }
    }

    public func name(of speaker: String) -> String {
        if let name = speakerNames[speaker], !name.isEmpty { return name }
        return speaker == Speaker.me ? tr("Me") : tr("Speaker \(speaker.dropFirst())")
    }
}

public func clock(_ seconds: Double) -> String {
    // The times of an AI or of a file may be anything.
    let s = Int(seconds > 0 ? min(seconds, 1e9) : 0)
    return s >= 3600
        ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
        : String(format: "%02d:%02d", s / 60, s % 60)
}

/// "05:12" or "1:05:12" to seconds.
public func seconds(ofClock text: String) -> Double? {
    let parts = text.trimmingCharacters(in: CharacterSet(charactersIn: "[]() ")).split(separator: ":").map { Double($0) }
    guard (2...3).contains(parts.count), !parts.contains(nil) else { return nil }
    let all = parts.reduce(0) { $0 * 60 + $1! }
    // "nan" and "inf" are numbers too.
    return all.isFinite && abs(all) < 1e9 ? all : nil
}
