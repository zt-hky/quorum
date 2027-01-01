import Foundation

// What the user changes by hand in a transcript and in the minutes.

extension Meeting {
    /// Notes changed on two sides since `base`: a side that did not touch them yields, and otherwise both are kept.
    public static func merged(notes mine: String, _ theirs: String, base: String?) -> String {
        if mine == base || mine.isEmpty || theirs.contains(mine) { return theirs }
        if theirs == base || theirs.isEmpty || mine.contains(theirs) { return mine }
        return "\(mine)\n\(theirs)"
    }
}

extension [Minutes.Block] {
    /// With no task ticked: two texts that differ only in ticks are equal like this.
    public var unticked: [Minutes.Block] { map { var block = $0; block.done = false; return block } }
}

extension Transcript {
    /// Where a turn the screen showed stands now. It may have moved; one that was changed meanwhile is not found.
    public func place(of turn: Turn) throws -> Int {
        guard let i = turns.firstIndex(where: { $0.t0 == turn.t0 && $0.speaker == turn.speaker && $0.text == turn.text }) else {
            throw ServiceError(tr("A newer result arrived while you were editing. It is shown now; make your change again."))
        }
        return i
    }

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

    /// The time a line of the notes begins with, and the words after it.
    public struct Stamp: Equatable, Sendable {
        public var clock: String, isStarred: Bool, words: String
        /// What stands before the words in the file.
        public var prefix: String { "[\(clock)] " + (isStarred ? "\(star) " : "") }
    }

    public static func stamp(of line: String) -> Stamp? {
        guard line.hasPrefix("["), let close = line.firstIndex(of: "]"), seconds(ofClock: String(line[...close])) != nil else { return nil }
        var rest = line[line.index(after: close)...].drop { $0 == " " }
        let isStarred = rest.hasPrefix(star)
        if isStarred { rest = rest.dropFirst(star.count).drop { $0 == " " } }
        return Stamp(clock: String(line[line.index(after: line.startIndex)..<close]), isStarred: isStarred, words: String(rest))
    }

    /// Notes with one more line.
    public static func adding(_ line: String, to notes: String) -> String {
        notes.isEmpty || notes.hasSuffix("\n") ? notes + line : notes + "\n" + line
    }

    /// Notes with one more line that is about the moment `seconds`, before the first one that is about a later moment.
    public static func adding(_ line: String, at seconds: Double, to notes: String) -> String {
        var lines = notes.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let later = lines.firstIndex { stamp(of: $0).flatMap { QuorumCore.seconds(ofClock: $0.clock) }.map { $0 > seconds.rounded(.down) } ?? false }
        guard let later else { return adding(line, to: notes) }
        lines.insert(line, at: later)
        return lines.joined(separator: "\n")
    }

    public static func marks(in notes: String) -> [(t: Double, text: String)] {
        notes.split(whereSeparator: \.isNewline).compactMap { line in
            guard let stamp = stamp(of: String(line)), stamp.isStarred, let t = seconds(ofClock: stamp.clock) else { return nil }
            return (t, stamp.words.trimmingCharacters(in: .whitespaces))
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
