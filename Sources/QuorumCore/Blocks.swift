import Foundation

// The minutes as a document: a list of blocks, which the editor changes and every export is made from.

/// Text with styles on stretches of it. A line break inside it is a break within one block.
public struct RichText: Hashable, Sendable, ExpressibleByStringLiteral {
    public struct Style: OptionSet, Codable, Hashable, Sendable {
        public var rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let bold = Style(rawValue: 1), italic = Style(rawValue: 2), underline = Style(rawValue: 4),
                          strikethrough = Style(rawValue: 8), highlight = Style(rawValue: 16),
                          code = Style(rawValue: 32)
    }

    public struct Run: Hashable, Sendable {
        public var text: String
        public var style: Style
        public var link: String?
        public init(_ text: String, _ style: Style = [], link: String? = nil) {
            self.text = text
            self.style = style
            self.link = link
        }
    }

    /// No run is empty and no two neighbours look the same, so that equal texts compare equal.
    public private(set) var runs: [Run] = []

    public init(_ text: String = "") {
        if !text.isEmpty { runs = [Run(text)] }
    }

    public init(runs: [Run]) { runs.forEach { append($0) } }
    public init(stringLiteral value: String) { self.init(value) }

    public var plain: String { runs.count == 1 ? runs[0].text : runs.map(\.text).joined() }
    public var isEmpty: Bool { runs.isEmpty }
    /// Nothing to read in it.
    public var isBlank: Bool { runs.allSatisfy { $0.text.allSatisfy(\.isWhitespace) } }

    public mutating func append(_ run: Run) {
        guard !run.text.isEmpty else { return }
        if let last = runs.indices.last, runs[last].style == run.style, runs[last].link == run.link {
            runs[last].text += run.text
        } else {
            runs.append(run)
        }
    }

    public mutating func append(_ other: RichText) { other.runs.forEach { append($0) } }

    public static func + (a: RichText, b: RichText) -> RichText {
        var out = a
        out.append(b)
        return out
    }

    /// Without the blanks and line breaks around it.
    public var trimmed: RichText {
        var list = runs
        while let first = list.first {
            let cut = String(first.text.drop(while: \.isWhitespace))
            if cut.isEmpty { list.removeFirst() } else { list[0].text = cut; break }
        }
        while let last = list.last {
            var cut = last.text
            while cut.last?.isWhitespace == true { cut.removeLast() }
            if cut.isEmpty { list.removeLast() } else { list[list.count - 1].text = cut; break }
        }
        return RichText(runs: list)
    }

    /// The same text with every line break as `separator`.
    public func joiningLines(_ separator: String) -> RichText {
        RichText(runs: runs.map { Run($0.text.replacingOccurrences(of: "\n", with: separator), $0.style, link: $0.link) })
    }
}

/// Plain text is written as a string; only styled text needs more, so that files stay small.
extension RichText: Codable {
    private struct Coded: Codable {
        var t: String
        var s: Int?
        var l: String?
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let text = try? c.decode(String.self) {
            self.init(text)
            return
        }
        self.init(runs: ((try? c.decode([Lossy<Piece>].self)) ?? []).compactMap(\.value?.run))
    }

    private struct Piece: Decodable {
        var run: Run
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let text = try? c.decode(String.self) {
                run = Run(text)
            } else {
                let coded = try c.decode(Coded.self)
                run = Run(coded.t, Style(rawValue: coded.s ?? 0), link: coded.l)
            }
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        guard runs.contains(where: { !$0.style.isEmpty || $0.link != nil }) else { return try c.encode(plain) }
        try c.encode(runs.map { Coded(t: $0.text, s: $0.style.isEmpty ? nil : $0.style.rawValue, l: $0.link) })
    }
}

extension Minutes {
    /// One paragraph, list item, task or table of the minutes.
    public struct Block: Hashable, Sendable {
        public enum Kind: String, Codable, CaseIterable, Sendable {
            case title, heading, subheading, paragraph, bullet, numbered, task, quote, divider, table

            public var isList: Bool { self == .bullet || self == .numbered || self == .task }
            public var isHeading: Bool { self == .title || self == .heading || self == .subheading }
        }

        public var kind: Kind
        public var text: RichText
        public var indent: Int
        /// The moment of the recording it comes from.
        public var t: Double?
        // Of a task.
        public var done: Bool
        public var owner: String?
        public var due: String?
        /// `due` as YYYY-MM-DD, when that is known.
        public var dueDate: String?
        /// Of a table; the first row is the header.
        public var rows: [[RichText]]
        /// Of a heading that stands for a section the minutes came with, so that an output can leave it out.
        public var part: Output.Part?

        public static let deepest = 4

        public init(_ kind: Kind = .paragraph, _ text: RichText = "", indent: Int = 0, t: Double? = nil, done: Bool = false, owner: String? = nil,
                    due: String? = nil, dueDate: String? = nil, rows: [[RichText]] = [], part: Output.Part? = nil) {
            self.kind = kind
            self.text = text
            self.indent = indent
            self.t = t
            self.done = done
            self.owner = owner
            self.due = due
            self.dueDate = dueDate
            self.rows = rows
            self.part = part
        }

        public static func table(_ rows: [[RichText]]) -> Block { Block(.table, rows: rows) }

        /// The task it is, to show and change its owner and day.
        public var action: Action {
            get {
                var action = Action(task: text.plain, owner: owner, due: due, dueDate: dueDate, t: t)
                action.done = done
                return action
            }
            set { (done, owner, due, dueDate) = (newValue.done, newValue.owner, newValue.due, newValue.dueDate) }
        }

        /// Whether it shows nothing: exports leave it out.
        public var isBlank: Bool {
            switch kind {
            case .divider: false
            case .table: rows.allSatisfy { $0.allSatisfy(\.isBlank) }
            default: text.isBlank
            }
        }

        /// The number each numbered item shows; 0 for the other blocks. A list starts again after anything that is not a list.
        public static func numbers(_ blocks: [Block]) -> [Int] {
            var counts = [Int](repeating: 0, count: deepest + 1)
            return blocks.map { block in
                let level = min(max(block.indent, 0), deepest)
                guard block.kind.isList else {
                    counts = counts.map { _ in 0 }
                    return 0
                }
                for i in (level + 1)..<counts.count { counts[i] = 0 }
                counts[level] = block.kind == .numbered ? counts[level] + 1 : 0
                return counts[level]
            }
        }
    }

    /// What the minutes read as: the user's own document, or else the fields the writer returned, set out in the order of the exports.
    /// Setting it keeps the document and finds in it again the fields that reminders, apps and outputs read.
    public var body: [Block] {
        get { blocks ?? composed }
        set {
            blocks = newValue
            derive(newValue)
        }
    }

    private var composed: [Block] {
        var out: [Block] = []
        func heading(_ text: String, _ part: Output.Part) { out.append(Block(.heading, RichText(text), part: part)) }
        func bullets(_ points: [Point]) { out += points.map { Block(.bullet, RichText($0.text), t: $0.t) } }

        if !summary.isEmpty {
            heading(tr("Summary"), .summary)
            out += summary.split(whereSeparator: \.isNewline).map { Block(.paragraph, RichText(String($0))) }
        }
        if !decisions.isEmpty {
            heading(tr("Decisions"), .decisions)
            bullets(decisions)
        }
        if !actions.isEmpty {
            heading(tr("To do"), .actions)
            // Older versions wrote what was not known as "".
            func known(_ text: String?) -> String? { text?.isEmpty == false ? text : nil }
            out += actions.map { Block(.task, RichText($0.task), t: $0.t, done: $0.done, owner: known($0.owner), due: known($0.due), dueDate: known($0.dueDate)) }
        }
        if !topics.isEmpty {
            heading(tr("Topics"), .topics)
            for topic in topics {
                out.append(Block(.subheading, RichText(topic.title)))
                bullets(topic.points)
                if let table = topic.table { out.append(.table(table.map { $0.map { RichText($0) } })) }
            }
        }
        if !questions.isEmpty {
            heading((kind ?? .general).questions, .questions)
            bullets(questions)
        }
        return out
    }

    /// The text before the first heading and under "Summary" is the summary; tasks count wherever they stand; a heading the user
    /// made is a topic.
    private mutating func derive(_ blocks: [Block]) {
        var lines: [String] = [], decisions: [Point] = [], actions: [Action] = [], topics: [Topic] = [], questions: [Point] = []
        var section = Output.Part.summary, topic: Int?, sectionTitle = ""

        func topicHere() -> Int {
            if let topic { return topic }
            topics.append(Topic(title: sectionTitle, points: []))
            topic = topics.count - 1
            return topics.count - 1
        }
        func add(_ text: String, _ t: Double?) {
            guard !text.allSatisfy(\.isWhitespace) else { return }
            switch section {
            case .summary: lines.append(text)
            case .decisions: decisions.append(Point(text, t: t))
            case .questions: questions.append(Point(text, t: t))
            case .topics:
                let i = topicHere()
                topics[i].points.append(Point(text, t: t))
            case .actions, .notes, .transcript: break
            }
        }

        for block in blocks {
            switch block.kind {
            case .title, .heading:
                topic = nil
                sectionTitle = block.text.plain
                section = block.part ?? .topics
                if block.part == nil, !block.text.isBlank {
                    topics.append(Topic(title: sectionTitle, points: []))
                    topic = topics.count - 1
                }
                if section == .topics, block.part != nil { sectionTitle = tr("Topics") }
            case .subheading:
                if section == .topics, !block.text.isBlank {
                    topics.append(Topic(title: block.text.plain, points: []))
                    topic = topics.count - 1
                }
            case .task:
                if !block.text.isBlank { actions.append(block.action) }
            case .table:
                let rows = block.rows.map { $0.map(\.plain) }
                if section == .topics, !block.isBlank {
                    let i = topicHere()
                    if topics[i].table == nil {
                        topics[i].table = rows
                        continue
                    }
                }
                for row in rows.dropFirst() { add(row.filter { !$0.isEmpty }.joined(separator: " · "), nil) }
            case .divider: break
            case .paragraph, .bullet, .numbered, .quote: add(block.text.plain, block.t)
            }
        }
        (summary, self.decisions, self.actions, self.topics, self.questions) = (lines.joined(separator: "\n"), decisions, actions, topics, questions)
    }

    /// Ticks one of `actions`, in the document as well.
    public mutating func finish(_ index: Int) {
        guard actions.indices.contains(index) else { return }
        actions[index].done = true
        // In the order `derive` found them.
        let places = (blocks ?? []).indices.filter { blocks![$0].kind == .task && !blocks![$0].text.isBlank }
        if places.indices.contains(index) { blocks![places[index]].done = true }
    }

    /// Moves every moment by `offset` seconds.
    mutating func shift(by offset: Double) {
        func move(_ points: inout [Point]) { for i in points.indices { points[i].t = points[i].t.map { $0 + offset } } }
        for i in topics.indices { move(&topics[i].points) }
        move(&decisions)
        move(&questions)
        for i in actions.indices { actions[i].t = actions[i].t.map { $0 + offset } }
        for i in (blocks ?? []).indices { blocks![i].t = blocks![i].t.map { $0 + offset } }
    }

    /// Takes the sections of `parts` out of an edited document: each from its heading to the next one. Tasks go only when the
    /// tasks do, wherever they stand.
    mutating func leaveOut(_ parts: Set<Output.Part>) {
        var section = Output.Part.summary
        blocks = blocks?.filter { block in
            if block.kind == .title || block.kind == .heading { section = block.part ?? .topics }
            if block.kind == .task { return !parts.contains(.actions) }
            return !parts.contains(section)
        }
    }
}

extension Minutes.Block: Codable {
    private enum CodingKeys: CodingKey { case kind, text, indent, t, done, owner, due, dueDate, rows, part }

    /// A newer version may add kinds and fields; what is not known here stays readable as a paragraph.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ usual: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? usual }
        self.init(value(.kind, .paragraph), value(.text, RichText()), indent: min(max(value(.indent, 0), 0), Self.deepest), t: value(.t, nil),
                  done: value(.done, false), owner: value(.owner, nil), due: value(.due, nil), dueDate: value(.dueDate, nil),
                  rows: value(.rows, []), part: value(.part, nil))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        if !text.isEmpty { try c.encode(text, forKey: .text) }
        if indent != 0 { try c.encode(indent, forKey: .indent) }
        try c.encodeIfPresent(t, forKey: .t)
        if done { try c.encode(done, forKey: .done) }
        try c.encodeIfPresent(owner, forKey: .owner)
        try c.encodeIfPresent(due, forKey: .due)
        try c.encodeIfPresent(dueDate, forKey: .dueDate)
        if !rows.isEmpty { try c.encode(rows, forKey: .rows) }
        try c.encodeIfPresent(part, forKey: .part)
    }
}
