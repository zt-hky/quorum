import Foundation

// What the user changes by hand in a transcript and in the minutes.

extension Transcript {
    /// Speakers in the order they first talk.
    public var speakers: [String] {
        var seen: Set<String> = []
        return turns.compactMap { seen.insert($0.speaker).inserted ? $0.speaker : nil }
    }

    /// Each speaker's part of the talking time, largest first.
    public var shares: [(speaker: String, part: Double)] {
        var time: [String: Double] = [:]
        for t in turns { time[t.speaker, default: 0] += max(t.t1 - t.t0, 0) }
        let total = max(time.values.reduce(0, +), 0.001)
        return time.map { ($0.key, $0.value / total) }.sorted { ($0.1, $1.0) > ($1.1, $0.0) }
    }

    /// A voice nobody in the meeting has yet.
    public func newSpeaker(besides taken: some Sequence<String> = []) -> String {
        let used = Set(turns.map(\.speaker)).union(taken)
        return (1...).lazy.map(Speaker.remote).first { !used.contains($0) }!
    }

    /// One turn was said by somebody else.
    public mutating func assign(_ turn: Int, to speaker: String) {
        guard let i = turns.firstIndex(where: { $0.id == turn }), turns[i].speaker != speaker else { return }
        turns[i].speaker = speaker
        edited = true
    }

    /// Cuts a turn in two before its word number `word`; the second half can then go to another speaker.
    public mutating func split(_ turn: Int, before word: Int) {
        guard let i = turns.firstIndex(where: { $0.id == turn }) else { return }
        let old = turns[i], words = old.words
        guard word > 0, word < words.count, old.starts.count == words.count else { return }
        var first = old, second = old
        first.text = words[..<word].joined(separator: " ")
        first.starts = Array(old.starts[..<word])
        first.t1 = min(old.starts[word], old.t1)
        second.text = words[word...].joined(separator: " ")
        second.starts = Array(old.starts[word...])
        second.t0 = old.starts[word]
        turns.replaceSubrange(i...i, with: [first, second])
        renumber()
    }

    /// Undoes a cut: the turn becomes the end of the one before it, whose speaker it takes.
    public mutating func joinWithPrevious(_ turn: Int) {
        guard let i = turns.firstIndex(where: { $0.id == turn }), i > 0 else { return }
        let next = turns.remove(at: i)
        turns[i - 1].text += " " + next.text
        turns[i - 1].starts += next.starts
        turns[i - 1].t1 = max(turns[i - 1].t1, next.t1)
        renumber()
    }

    /// The ID of a turn is its place, here as everywhere a transcript is made.
    private mutating func renumber() {
        for i in turns.indices { turns[i].id = i }
        edited = true
    }

    /// Where to listen for a few seconds to know a voice: the start of the longest thing it says.
    public func sample(of speaker: String) -> Double? {
        turns.filter { $0.speaker == speaker }.max { $0.t1 - $0.t0 < $1.t1 - $1.t0 }?.t0
    }
}

extension Turn {
    /// The number of the word a cursor stands in or before, for a cut at that place.
    public func word(atCharacter offset: Int) -> Int {
        let characters = Array(text)
        var started = 0
        for i in 0..<min(max(offset, 0), characters.count) where !characters[i].isWhitespace && (i == 0 || characters[i - 1].isWhitespace) { started += 1 }
        // A cursor inside a word cuts before that word.
        let inside = offset > 0 && offset < characters.count && !characters[offset - 1].isWhitespace && !characters[offset].isWhitespace
        return inside ? started - 1 : started
    }
}

extension Meeting {
    /// After two voices became one in the transcripts: the name of the one that is gone goes with it, and later runs join them too.
    public mutating func merge(_ speaker: String, into other: String) {
        if let name = speakerNames.removeValue(forKey: speaker), !name.isEmpty, (speakerNames[other] ?? "").isEmpty {
            speakerNames[other] = name
            if recognised.contains(speaker) { recognised.insert(other) }
        }
        recognised.remove(speaker)
        suggested[speaker] = nil
        merged.insert(other)
        onMic.remove(speaker)
    }
}

extension Minutes {
    /// The lists of the minutes that take lines.
    public enum Section: Hashable, Sendable { case decisions, actions, questions, topic(Int) }

    public func count(_ section: Section) -> Int {
        switch section {
        case .decisions: decisions.count
        case .actions: actions.count
        case .questions: questions.count
        case .topic(let n): topics.indices.contains(n) ? topics[n].points.count : 0
        }
    }

    private subscript(points section: Section) -> [Point] {
        get {
            switch section {
            case .decisions: decisions
            case .questions: questions
            case .topic(let n): topics.indices.contains(n) ? topics[n].points : []
            case .actions: []
            }
        }
        set {
            switch section {
            case .decisions: decisions = newValue
            case .questions: questions = newValue
            case .topic(let n): if topics.indices.contains(n) { topics[n].points = newValue }
            case .actions: break
            }
        }
    }

    /// An empty line at the end, to be typed into. Returns its place.
    @discardableResult
    public mutating func add(to section: Section) -> Int {
        if section == .actions { actions.append(Action(task: "")) } else { self[points: section].append(Point("")) }
        return count(section) - 1
    }

    public mutating func remove(_ index: Int, from section: Section) {
        guard index >= 0, index < count(section) else { return }
        if section == .actions { actions.remove(at: index) } else { self[points: section].remove(at: index) }
    }

    /// One place up (-1) or down (1).
    public mutating func move(_ index: Int, by step: Int, in section: Section) {
        let to = index + step
        guard index >= 0, index < count(section), to >= 0, to < count(section) else { return }
        if section == .actions { actions.swapAt(index, to) } else { self[points: section].swapAt(index, to) }
    }

    /// A decision or a point that is really something to do.
    public mutating func makeTask(_ index: Int, from section: Section) {
        guard section != .actions, index >= 0, index < count(section) else { return }
        let point = self[points: section].remove(at: index)
        actions.append(Action(task: point.text, t: point.t))
    }
}

extension Minutes.Action {
    /// The day as a date, for reminders and sorting, and as the user reads it. Days are the user's own, not Greenwich's.
    public var day: Date? {
        get { dueDate.flatMap { try? Self.dayStyle.parse($0) } }
        set {
            dueDate = newValue?.formatted(Self.dayStyle)
            due = newValue?.formatted(Date.FormatStyle(locale: L10n.locale).weekday(.abbreviated).day().month(.abbreviated))
        }
    }

    private static var dayStyle: Date.ISO8601FormatStyle { .init(timeZone: .current).year().month().day().dateSeparator(.dash) }
}

/// A moment the user marked while it happened: a line of the notes, `[12:34] ★ what`, that the writer of the minutes looks at first.
public enum Moments {
    public static let star = "★"

    public static func line(at seconds: Double, _ text: String = "") -> String {
        "[\(clock(seconds))] \(star)" + (text.isEmpty ? "" : " \(text)")
    }

    /// Notes with one more line.
    public static func adding(_ line: String, to notes: String) -> String {
        notes.isEmpty || notes.hasSuffix("\n") ? notes + line : notes + "\n" + line
    }

    public static func marks(in notes: String) -> [(t: Double, text: String)] {
        notes.split(whereSeparator: \.isNewline).compactMap { line in
            guard line.hasPrefix("["), let close = line.firstIndex(of: "]"), let t = seconds(ofClock: String(line[...close])) else { return nil }
            let rest = line[line.index(after: close)...].trimmingCharacters(in: .whitespaces)
            guard rest.hasPrefix(star) else { return nil }
            return (t, rest.dropFirst(star.count).trimmingCharacters(in: .whitespaces))
        }
    }
}

/// A short line for the chat of a call that asks the others whether recording is fine. In the language of the minutes, because
/// that is the language of the meeting.
public enum Consent {
    public static func line(language: String) -> String {
        language == "vi"
            ? "Mình đang ghi lại cuộc họp này để viết biên bản, mọi người đồng ý nhé?"
            : "I am recording this meeting to write the minutes. Is that fine with everyone?"
    }
}
